-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — frete de VENDA com caminhão próprio é despesa da venda, não custo do lote (PCT-11 · FRO-04)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: o apontamento do caminhão próprio nascia com o lote informado no frete, também no frete
-- de VENDA; o rateio por cabeça-dia espalhava o custo da viagem entre os animais que ficaram no
-- lote, e a despesa de frete de venda do CPV só somava o valor da transportadora de fora.
-- Agora: no frete de VENDA o apontamento fica SEM lote (o lote segue gravado em
-- frota_fretes.lote_id para consulta) e vw_frota_cpv_vendidos soma o custo do caminhão próprio
-- (apontamento) à despesa de frete de venda do mês.
-- Corpo da função e da visão partem da definição VIVA no banco (09/12/2026).
-- Os apontamentos já gravados com lote NÃO são mexidos aqui: ver
-- 20261220130000_corrige_apontamentos_frete_venda.sql (o dono aplica). Idempotente.

CREATE OR REPLACE FUNCTION public.frota_frete_salvar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_auth_tenant();
    v_id uuid := NULLIF(p->>'id', '')::uuid;
    v_old public.frota_fretes%ROWTYPE;
    v_tipo text := upper(btrim(COALESCE(p->>'tipo', '')));
    v_data date := COALESCE(NULLIF(p->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_origem text := NULLIF(btrim(COALESCE(p->>'origem', '')), '');
    v_destino text := NULLIF(btrim(COALESCE(p->>'destino', '')), '');
    v_lote uuid := NULLIF(p->>'lote_id', '')::uuid;
    v_cabecas integer := NULLIF(p->>'cabecas', '')::integer;
    v_peso numeric := NULLIF(p->>'peso_kg', '')::numeric;
    v_maq uuid := NULLIF(p->>'maquina_id', '')::uuid;
    v_uso numeric := NULLIF(p->>'uso', '')::numeric;
    v_oper text := NULLIF(btrim(COALESCE(p->>'operador', '')), '');
    v_transp uuid := NULLIF(p->>'transportadora_id', '')::uuid;
    v_terc numeric := COALESCE(NULLIF(p->>'valor_terceiro', '')::numeric, 0);
    v_venc_pag date := NULLIF(p->>'vencimento_pagar', '')::date;
    v_metodo text := NULLIF(btrim(COALESCE(p->>'metodo_pagamento', '')), '');
    v_cli uuid := NULLIF(p->>'cliente_id', '')::uuid;
    v_cobr numeric := COALESCE(NULLIF(p->>'valor_cobrado', '')::numeric, 0);
    v_venc_rec date := NULLIF(p->>'vencimento_receber', '')::date;
    v_obs text := NULLIF(btrim(COALESCE(p->>'observacao', '')), '');
    v_fazenda uuid;
    v_apont uuid;
    v_conta_pag uuid;
    v_conta_rec uuid;
    v_rotulo text;
    v_desc text;
    v_centro text;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    -- frete de VENDA é despesa da venda daquela carga: o apontamento do caminhão NÃO vai para o lote
    -- (senão o custo cairia nos animais que ficaram). O lote continua em frota_fretes.lote_id.
    v_lote_apont uuid;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para lançar fretes.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('COMPRA', 'VENDA', 'INTERNO', 'PRESTACAO') THEN
        RAISE EXCEPTION 'Escolha o tipo do frete (compra, venda, interno ou prestação a terceiros).' USING ERRCODE = '22023';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do frete (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_origem IS NULL OR v_destino IS NULL THEN
        RAISE EXCEPTION 'Informe a origem e o destino do frete.' USING ERRCODE = '22023';
    END IF;
    IF v_terc < 0 OR v_cobr < 0 THEN
        RAISE EXCEPTION 'Valores do frete não podem ser negativos.' USING ERRCODE = '22023';
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_old FROM public.frota_fretes WHERE id = v_id AND tenant_id = v_t FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
        END IF;
        IF v_old.tipo <> v_tipo THEN
            RAISE EXCEPTION 'O frete não muda de tipo: exclua e lance de novo.' USING ERRCODE = '22023';
        END IF;
    END IF;

    -- fonte de custo / receita por tipo
    IF v_maq IS NULL AND v_terc <= 0 THEN
        RAISE EXCEPTION 'Informe o custo do frete: caminhão próprio (máquina e uso) ou valor da transportadora.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NOT NULL AND COALESCE(v_uso, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o uso do caminhão (km ou horas) neste frete.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NULL AND v_uso IS NOT NULL THEN
        RAISE EXCEPTION 'Selecione o caminhão do uso informado.' USING ERRCODE = '22023';
    END IF;
    IF v_terc > 0 AND v_transp IS NULL AND v_venc_pag IS NOT NULL THEN
        RAISE EXCEPTION 'Informe a transportadora para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_tipo = 'PRESTACAO' THEN
        IF v_maq IS NULL THEN
            RAISE EXCEPTION 'Prestação de serviço usa caminhão próprio: selecione a máquina.' USING ERRCODE = '22023';
        END IF;
        IF v_cobr <= 0 OR v_cli IS NULL THEN
            RAISE EXCEPTION 'Informe o cliente e o valor cobrado pelo frete.' USING ERRCODE = '22023';
        END IF;
        v_lote := NULL;
    ELSE
        IF v_cobr > 0 OR v_cli IS NOT NULL THEN
            RAISE EXCEPTION 'Só a prestação de serviço a terceiros tem valor cobrado e cliente.' USING ERRCODE = '22023';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = v_lote AND l.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros x WHERE x.id = v_transp AND x.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Transportadora inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_maq IS NOT NULL THEN
        SELECT m.fazenda_id INTO v_fazenda FROM public.maquinas m WHERE m.id = v_maq AND m.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Caminhão inválido para este cliente.' USING ERRCODE = '23503';
        END IF;
    END IF;
    IF v_fazenda IS NULL AND v_lote IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda FROM public.lotes l WHERE l.id = v_lote;
    END IF;

    v_lote_apont := CASE WHEN v_tipo = 'VENDA' THEN NULL ELSE v_lote END;

    v_rotulo := CASE v_tipo WHEN 'COMPRA' THEN 'compra de animais' WHEN 'VENDA' THEN 'venda de animais'
                            WHEN 'INTERNO' THEN 'interno' ELSE 'prestação a terceiros' END;
    v_desc := 'Frete (' || v_rotulo || '): ' || v_origem || ' → ' || v_destino;
    v_centro := 'Frota: frete';

    -- apontamento do caminhão próprio (custo congelado no dia, rateado por cabeça-dia)
    IF v_maq IS NOT NULL THEN
        IF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.frota_apontamentos a WHERE a.id = v_old.apontamento_id) THEN
            IF v_old.maquina_id IS DISTINCT FROM v_maq THEN
                PERFORM set_config('frota.frete_apagando', 'on', true);
                DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
                v_apont := NULL;
            ELSE
                UPDATE public.frota_apontamentos
                   SET data = v_data, uso = v_uso, atividade = v_desc, lote_id = v_lote_apont, operador = v_oper
                 WHERE id = v_old.apontamento_id;
                v_apont := v_old.apontamento_id;
            END IF;
        END IF;
        IF v_apont IS NULL THEN
            INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador, observacao)
            VALUES (v_t, v_maq, v_data, v_uso, v_desc, v_lote_apont, v_oper, 'Gerado pelo frete')
            RETURNING id INTO v_apont;
        END IF;
    ELSIF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL THEN
        PERFORM set_config('frota.frete_apagando', 'on', true);
        DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
    END IF;

    -- conta a pagar da transportadora
    v_conta_pag := CASE WHEN v_id IS NOT NULL THEN v_old.conta_pagar_id END;
    IF v_terc > 0 AND v_venc_pag IS NOT NULL THEN
        v_conta_pag := public.fn_frota_titulo_grava(v_conta_pag, v_t, v_fazenda, v_transp, v_desc, v_terc, v_venc_pag,
                                                    v_metodo, public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_pag IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(v_conta_pag, v_t, 'tirar o valor de transportadora deste frete');
        v_conta_pag := NULL;
    END IF;

    -- conta a receber (prestação a terceiros)
    v_conta_rec := CASE WHEN v_id IS NOT NULL THEN v_old.conta_receber_id END;
    IF v_tipo = 'PRESTACAO' AND v_venc_rec IS NOT NULL THEN
        v_conta_rec := public.fn_frota_recebivel_grava(v_conta_rec, v_t, v_fazenda, v_cli, v_desc, v_cobr, v_venc_rec,
                                                       public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_rec IS NOT NULL THEN
        PERFORM public.fn_frota_recebivel_remove(v_conta_rec, v_t, 'tirar a cobrança deste frete');
        v_conta_rec := NULL;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.frota_fretes (tenant_id, fazenda_id, tipo, data, origem, destino, lote_id, cabecas, peso_kg,
                                         maquina_id, uso, operador, apontamento_id, transportadora_id, valor_terceiro,
                                         conta_pagar_id, cliente_id, valor_cobrado, conta_receber_id, observacao)
        VALUES (v_t, v_fazenda, v_tipo, v_data, v_origem, v_destino, v_lote, v_cabecas, v_peso,
                v_maq, v_uso, v_oper, v_apont, v_transp, v_terc,
                v_conta_pag, v_cli, v_cobr, v_conta_rec, v_obs)
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.frota_fretes
           SET fazenda_id = v_fazenda, data = v_data, origem = v_origem, destino = v_destino, lote_id = v_lote,
               cabecas = v_cabecas, peso_kg = v_peso, maquina_id = v_maq, uso = v_uso, operador = v_oper,
               apontamento_id = v_apont, transportadora_id = v_transp, valor_terceiro = v_terc,
               conta_pagar_id = v_conta_pag, cliente_id = v_cli, valor_cobrado = v_cobr,
               conta_receber_id = v_conta_rec, observacao = v_obs
         WHERE id = v_id AND tenant_id = v_t;
    END IF;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE VIEW public.vw_frota_cpv_vendidos
WITH (security_invoker = true) AS
WITH baixados AS (
         SELECT a_1.id AS animal_id,
            a_1.tenant_id,
            date_trunc('month'::text, a_1.baixa_data::timestamp with time zone)::date AS mes
           FROM animais a_1
          WHERE a_1.deleted_at IS NULL AND a_1.baixa_data IS NOT NULL AND (upper(a_1.status) = ANY (ARRAY['VENDIDO'::text, 'ABATIDO'::text]))
        ), animais_mes AS (
         SELECT b.tenant_id,
            b.mes,
            count(*) AS animais,
            COALESCE(sum(( SELECT sum(v_1.custo_rateado) AS sum
                   FROM vw_frota_maquinario_animal v_1
                  WHERE v_1.animal_id = b.animal_id)), 0::numeric) AS maquinario,
            COALESCE(sum(( SELECT sum(v_1.custo_rateado) AS sum
                   FROM vw_frota_frete_animal v_1
                  WHERE v_1.animal_id = b.animal_id)), 0::numeric) AS frete_do_animal
           FROM baixados b
          GROUP BY b.tenant_id, b.mes
        ), venda_mes AS (
         SELECT f.tenant_id,
            date_trunc('month'::text, f.data::timestamp with time zone)::date AS mes,
            sum(f.valor_terceiro + COALESCE(ap.custo_total, 0::numeric)) AS frete_venda_terceiro
           FROM frota_fretes f
             LEFT JOIN frota_apontamentos ap ON ap.id = f.apontamento_id
          WHERE f.tipo = 'VENDA'::text
          GROUP BY f.tenant_id, (date_trunc('month'::text, f.data::timestamp with time zone)::date)
        )
 SELECT COALESCE(a.tenant_id, v.tenant_id) AS tenant_id,
    COALESCE(a.mes, v.mes) AS mes,
    COALESCE(a.animais, 0::bigint) AS animais_baixados,
    round(COALESCE(a.maquinario, 0::numeric), 2) AS maquinario_vendidos,
    round(COALESCE(a.frete_do_animal, 0::numeric), 2) AS frete_compra_interno_vendidos,
    round(COALESCE(v.frete_venda_terceiro, 0::numeric), 2) AS despesa_frete_venda,
    round(COALESCE(a.maquinario, 0::numeric) + COALESCE(a.frete_do_animal, 0::numeric) + COALESCE(v.frete_venda_terceiro, 0::numeric), 2) AS cpv_total
   FROM animais_mes a
     FULL JOIN venda_mes v ON v.tenant_id = a.tenant_id AND v.mes = a.mes;;

GRANT SELECT ON public.vw_frota_cpv_vendidos TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
