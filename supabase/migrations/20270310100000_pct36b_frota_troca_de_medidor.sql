-- PCT-36b (FRO-12 item 1) — troca de horímetro/hodômetro.
-- Antes: toda leitura menor que a anterior era recusada, então painel trocado ou horímetro zerado
-- não tinha como ser registrado. Agora a RPC `frota_trocar_medidor` registra o ajuste
-- (frota_medidor_ajustes), coloca a leitura nova na máquina e guarda o deslocamento
-- (`maquinas.medidor_deslocamento` = leitura de antes − leitura nova, acumulado).
-- A partir daí:
--   * abastecimento só é comparado com leituras da mesma escala (antes/depois da troca);
--   * a revisão geral, os planos e os pneus da máquina são deslocados junto (na mesma transação),
--     então a próxima revisão e a vida útil continuam contando certo; por isso saem os CHECK >= 0
--     de manutencao_planos.ultimo_medidor e frota_pneus.medidor_instalacao (a referência pode ficar
--     negativa na escala nova, ex.: revisão feita em 5.000 h, painel zerado em 5.200 h → -200);
--   * custo por hora (vw_frota_custo_maquina) só usa leituras da escala atual; a depreciação soma o
--     deslocamento ao medidor atual (uso desde a compra continua contínuo).
-- Partiu das definições vivas de fn_abastecimento_valida, fn_frota_depreciacao_unidade e da view.
-- Não muda: medidor_aquisicao (segue >= 0, na escala contínua). Limitação: a conciliação mensal do
-- apontamento (PCT-28) e o MTBF seguem lendo o horímetro cru.

ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS medidor_deslocamento numeric NOT NULL DEFAULT 0;

ALTER TABLE public.manutencao_planos DROP CONSTRAINT IF EXISTS manutencao_planos_ultimo_medidor_check;
ALTER TABLE public.frota_pneus DROP CONSTRAINT IF EXISTS frota_pneus_medidor_instalacao_check;

CREATE TABLE IF NOT EXISTS public.frota_medidor_ajustes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    data date NOT NULL DEFAULT ((timezone('America/Sao_Paulo', now()))::date),
    leitura_anterior numeric NOT NULL CHECK (leitura_anterior >= 0),
    leitura_nova numeric NOT NULL CHECK (leitura_nova >= 0),
    motivo text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_frota_medidor_ajustes_maquina ON public.frota_medidor_ajustes (maquina_id, data DESC);
COMMENT ON TABLE public.frota_medidor_ajustes IS 'Troca/zeragem de horímetro ou hodômetro; só entra por frota_trocar_medidor.';

ALTER TABLE public.frota_medidor_ajustes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_medidor_ajustes_select ON public.frota_medidor_ajustes;
CREATE POLICY frota_medidor_ajustes_select ON public.frota_medidor_ajustes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.frota_medidor_ajustes;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR DELETE OR UPDATE ON public.frota_medidor_ajustes
    FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_medidor_ajustes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.frota_medidor_ajustes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- A leitura (data + momento do lançamento) é da escala atual quando nenhuma troca veio depois dela.
CREATE OR REPLACE FUNCTION public.fn_frota_leitura_na_escala_atual(p_maquina uuid, p_data date, p_criado timestamptz)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT NOT EXISTS (
        SELECT 1 FROM public.frota_medidor_ajustes j
         WHERE j.maquina_id = p_maquina
           AND (j.data > p_data OR (j.data = p_data AND j.created_at > COALESCE(p_criado, now()))));
$function$;

CREATE OR REPLACE FUNCTION public.frota_trocar_medidor(p_maquina uuid, p_leitura_nova numeric, p_motivo text, p_data date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_m record;
    v_usa_km boolean;
    v_atual numeric;
    v_delta numeric;
    v_data date := COALESCE(p_data, (timezone('America/Sao_Paulo', now()))::date);
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar o medidor da máquina.' USING ERRCODE = '42501';
    END IF;
    SELECT m.id, m.tenant_id, m.fazenda_id, m.nome, m.tipo_medidor, m.status, m.horimetro_atual, m.quilometragem_atual
      INTO v_m FROM public.maquinas m WHERE m.id = p_maquina FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_m.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_m.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: máquina de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_m.status = 'inactive' THEN
        RAISE EXCEPTION 'A máquina "%" está baixada: não troca de medidor.', v_m.nome USING ERRCODE = '22023';
    END IF;
    IF p_leitura_nova IS NULL OR p_leitura_nova < 0 THEN
        RAISE EXCEPTION 'Informe a leitura que o novo medidor mostra agora (zero ou mais).' USING ERRCODE = '22023';
    END IF;
    IF NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Informe o motivo da troca (ex.: painel trocado, horímetro quebrado).' USING ERRCODE = '22023';
    END IF;
    IF v_data > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data da troca (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;

    v_usa_km := public.fn_maquina_usa_km(v_m.tipo_medidor);
    v_atual := COALESCE(CASE WHEN v_usa_km THEN v_m.quilometragem_atual ELSE v_m.horimetro_atual END, 0);
    v_delta := v_atual - p_leitura_nova;
    IF v_delta = 0 THEN
        RAISE EXCEPTION 'A leitura nova é igual à atual (%): não há o que ajustar.', public.fn_frota_num(v_atual) USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.frota_medidor_ajustes (tenant_id, fazenda_id, maquina_id, data, leitura_anterior, leitura_nova, motivo)
    VALUES (v_m.tenant_id, v_m.fazenda_id, v_m.id, v_data, v_atual, round(p_leitura_nova, 2), btrim(p_motivo));

    -- ultimo_medidor_revisao espelha na revisão geral (fn_maquina_espelha_revisao_geral)
    UPDATE public.maquinas m
       SET horimetro_atual = CASE WHEN NOT v_usa_km THEN p_leitura_nova ELSE m.horimetro_atual END,
           quilometragem_atual = CASE WHEN v_usa_km THEN p_leitura_nova ELSE m.quilometragem_atual END,
           medidor_deslocamento = COALESCE(m.medidor_deslocamento, 0) + v_delta,
           ultimo_medidor_revisao = CASE WHEN m.ultimo_medidor_revisao IS NULL THEN NULL
                                         ELSE m.ultimo_medidor_revisao - v_delta END
     WHERE m.id = v_m.id;
    UPDATE public.manutencao_planos p
       SET ultimo_medidor = p.ultimo_medidor - v_delta
     WHERE p.maquina_id = v_m.id AND NOT p.revisao_base AND p.ultimo_medidor IS NOT NULL;
    UPDATE public.frota_pneus t
       SET medidor_instalacao = t.medidor_instalacao - v_delta
     WHERE t.maquina_id = v_m.id AND t.medidor_instalacao IS NOT NULL AND t.status = 'EM_USO';

    RETURN jsonb_build_object('success', true, 'leitura_anterior', v_atual, 'leitura_nova', p_leitura_nova, 'deslocamento', v_delta);
END;
$function$;
REVOKE ALL ON FUNCTION public.frota_trocar_medidor(uuid, numeric, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_trocar_medidor(uuid, numeric, text, date) TO authenticated;

-- Abastecimento: só compara com leituras da mesma escala (sem troca de medidor entre elas).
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
               -- PCT-36b: sem troca de medidor entre a leitura anterior e esta
               AND NOT EXISTS (SELECT 1 FROM public.frota_medidor_ajustes j
                                WHERE j.maquina_id = NEW.maquina_id AND j.data > a.data AND j.data <= NEW.data)
             ORDER BY a.data DESC, a.valor_medidor DESC LIMIT 1;
            IF FOUND AND NEW.valor_medidor < v_ref.valor_medidor THEN
                RAISE EXCEPTION 'A leitura do medidor (%) é menor que a do abastecimento anterior (% em %). Confira o horímetro/hodômetro ou registre a troca do medidor na máquina.',
                    public.fn_frota_num(NEW.valor_medidor), public.fn_frota_num(v_ref.valor_medidor),
                    to_char(v_ref.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            SELECT a.valor_medidor, a.data INTO v_ref
              FROM public.abastecimentos a
             WHERE a.maquina_id = NEW.maquina_id AND a.tenant_id = NEW.tenant_id AND a.id <> NEW.id
               AND a.valor_medidor IS NOT NULL AND a.data > NEW.data
               AND NOT EXISTS (SELECT 1 FROM public.frota_medidor_ajustes j
                                WHERE j.maquina_id = NEW.maquina_id AND j.data > NEW.data AND j.data <= a.data)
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

-- Depreciação: o uso desde a compra soma o deslocamento (medidor contínuo = atual + deslocamento).
CREATE OR REPLACE FUNCTION public.fn_frota_depreciacao_unidade(p_maquina uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT public.fn_frota_depreciacao_unidade_calc(
               m.valor_compra,
               COALESCE(m.valor_residual_pct, d.valor_residual_pct),
               COALESCE(m.vida_util_uso, d.vida_util_uso),
               (CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual ELSE m.horimetro_atual END)
                   + COALESCE(m.medidor_deslocamento, 0),
               m.medidor_aquisicao)
      FROM public.maquinas m
     CROSS JOIN LATERAL public.fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d
     WHERE m.id = p_maquina;
$function$;

-- Custo por hora/km: o trecho medido usa só leituras da escala atual do medidor.
CREATE OR REPLACE VIEW public.vw_frota_custo_maquina WITH (security_invoker = true) AS
WITH base AS (
         SELECT m.id AS maquina_id,
            m.tenant_id,
            m.fazenda_id,
            m.nome,
            m.tipo_medidor,
            m.status,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            m.valor_compra,
            fn_frota_depreciacao_unidade(m.id) AS deprec_unidade,
            COALESCE(m.vida_util_uso, d.vida_util_uso) AS vida_util_uso,
            COALESCE(m.valor_residual_pct, d.valor_residual_pct) AS residual_pct,
                CASE
                    WHEN fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual
                    ELSE m.horimetro_atual
                END + COALESCE(m.medidor_deslocamento, 0::numeric) - COALESCE(m.medidor_aquisicao, 0::numeric) AS uso_desde_compra,
            timezone('America/Sao_Paulo'::text, now())::date AS hoje,
            365 AS dias_janela
           FROM maquinas m
             CROSS JOIN LATERAL fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d(vida_util_uso, valor_residual_pct)
        ), ext AS (
         SELECT b.maquina_id,
            b.tenant_id,
            b.fazenda_id,
            b.nome,
            b.tipo_medidor,
            b.status,
            b.usa_km,
            b.valor_compra,
            b.deprec_unidade,
            b.vida_util_uso,
            b.residual_pct,
            b.uso_desde_compra,
            b.hoje,
            b.dias_janela,
            n.leituras,
            i.data AS t0,
            i.valor_medidor AS m0,
            f_1.data AS t1,
            f_1.valor_medidor AS m1
           FROM base b
             CROSS JOIN LATERAL ( SELECT count(*) AS leituras
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)) n
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
                  ORDER BY a.data, a.valor_medidor, a.created_at
                 LIMIT 1) i ON true
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
                  ORDER BY a.data DESC, a.valor_medidor DESC, a.created_at DESC
                 LIMIT 1) f_1 ON true
        ), calc AS (
         SELECT e.maquina_id,
            e.tenant_id,
            e.fazenda_id,
            e.nome,
            e.tipo_medidor,
            e.status,
            e.usa_km,
            e.valor_compra,
            e.deprec_unidade,
            e.vida_util_uso,
            e.residual_pct,
            e.uso_desde_compra,
            e.hoje,
            e.dias_janela,
            e.leituras,
            e.t0,
            e.m0,
            e.t1,
            e.m1,
                CASE
                    WHEN e.leituras >= 2 THEN e.t1 - e.t0
                    ELSE NULL::integer
                END AS dias_trecho,
                CASE
                    WHEN e.leituras >= 2 THEN e.m1 - e.m0
                    ELSE NULL::numeric
                END AS uso_trecho,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.valor_total) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS combustivel,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.litros) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS litros,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(o.custo) AS sum
                       FROM manutencao_frota o
                      WHERE o.maquina_id = e.maquina_id AND o.status <> 'cancelled'::text AND o.data_inicio > e.t0 AND o.data_inicio <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS manutencao,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(s.quantidade * COALESCE(s.custo_unitario, 0::numeric)) AS sum
                       FROM movimentacoes_estoque s
                      WHERE s.maquina_id = e.maquina_id AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL AND COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text AND NOT (EXISTS ( SELECT 1
                               FROM movimentacoes_estoque x
                              WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:'::text || s.id::text))) AND s.data_movimentacao > e.t0 AND s.data_movimentacao <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS insumos
           FROM ext e
        ), fin AS (
         SELECT c.maquina_id,
            c.tenant_id,
            c.fazenda_id,
            c.nome,
            c.tipo_medidor,
            c.status,
            c.usa_km,
            c.valor_compra,
            c.deprec_unidade,
            c.vida_util_uso,
            c.residual_pct,
            c.uso_desde_compra,
            c.hoje,
            c.dias_janela,
            c.leituras,
            c.t0,
            c.m0,
            c.t1,
            c.m1,
            c.dias_trecho,
            c.uso_trecho,
            c.combustivel,
            c.litros,
            c.manutencao,
            c.insumos,
                CASE
                    WHEN c.leituras >= 2 THEN c.deprec_unidade * GREATEST(COALESCE(c.uso_trecho, 0::numeric), 0::numeric)
                    ELSE 0::numeric
                END AS deprec,
                CASE
                    WHEN c.leituras < 3 THEN 'POUCAS_LEITURAS'::text
                    WHEN c.dias_trecho < 30 THEN 'TRECHO_CURTO'::text
                    WHEN COALESCE(c.uso_trecho, 0::numeric) <
                    CASE
                        WHEN c.usa_km THEN 1000
                        ELSE 50
                    END::numeric THEN 'USO_BAIXO'::text
                    ELSE NULL::text
                END AS motivo
           FROM calc c
        )
 SELECT maquina_id,
    tenant_id,
    fazenda_id,
    nome AS maquina_nome,
    status AS maquina_status,
    usa_km,
    dias_janela,
    round(combustivel, 2) AS combustivel,
    round(litros, 1) AS litros,
    round(manutencao, 2) AS manutencao,
    round(deprec, 2) AS depreciacao,
    round(combustivel + manutencao + insumos + deprec, 2) AS custo_total,
    leituras,
        CASE
            WHEN leituras >= 2 AND COALESCE(uso_trecho, 0::numeric) > 0::numeric THEN uso_trecho
            ELSE NULL::numeric
        END AS uso,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_por_unidade,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_variavel_por_unidade,
        CASE
            WHEN motivo IS NULL AND NOT usa_km THEN round((combustivel + manutencao + insumos + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_hora,
        CASE
            WHEN leituras >= 2 THEN t0
            ELSE NULL::date
        END AS data_ini_trecho,
        CASE
            WHEN leituras >= 2 THEN t1
            ELSE NULL::date
        END AS data_fim_trecho,
    dias_trecho,
    motivo AS motivo_sem_custo,
    round(deprec_unidade, 4) AS depreciacao_por_unidade,
    deprec_unidade = 0::numeric AND COALESCE(valor_compra, 0::numeric) > 0::numeric AND COALESCE(vida_util_uso, 0::numeric) > 0::numeric AND uso_desde_compra >= vida_util_uso AS depreciada,
    vida_util_uso,
    residual_pct AS valor_residual_pct,
    round(insumos, 2) AS insumos_estoque
   FROM fin f;
