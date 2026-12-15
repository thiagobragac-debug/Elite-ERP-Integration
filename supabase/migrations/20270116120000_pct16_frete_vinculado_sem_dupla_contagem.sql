-- PCT-16 (INT-13, FRO-05): o frete aponta para a compra, o embarque e a GTA, é cobrado por viagem/km/cabeça/@,
-- e o frete que já está no custo da compra (FOB) não entra de novo. Definição viva de 15/12/2026.
-- Depende de 20270116100000 (fn_frota_titulo_grava com documento, emissão e lote).

ALTER TABLE public.frota_fretes
    ADD COLUMN IF NOT EXISTS compra_id uuid REFERENCES public.lotes_compra(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS romaneio_id uuid REFERENCES public.romaneios(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS gta_numero text,
    ADD COLUMN IF NOT EXISTS documento text,
    ADD COLUMN IF NOT EXISTS km numeric,
    ADD COLUMN IF NOT EXISTS base_cobranca text NOT NULL DEFAULT 'VIAGEM',
    ADD COLUMN IF NOT EXISTS valor_unitario numeric;
ALTER TABLE public.frota_fretes DROP CONSTRAINT IF EXISTS frota_fretes_base_cobranca_check;
ALTER TABLE public.frota_fretes ADD CONSTRAINT frota_fretes_base_cobranca_check CHECK (base_cobranca IN ('VIAGEM', 'KM', 'CABECA', 'ARROBA'));
CREATE INDEX IF NOT EXISTS idx_frota_fretes_compra ON public.frota_fretes (compra_id) WHERE compra_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_frota_fretes_romaneio ON public.frota_fretes (romaneio_id) WHERE romaneio_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.frota_frete_salvar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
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
    -- PCT-16: vínculo com a origem, documento e base de cobrança
    v_compra uuid := NULLIF(p->>'compra_id', '')::uuid;
    v_rom uuid := NULLIF(p->>'romaneio_id', '')::uuid;
    v_gta text := NULLIF(btrim(COALESCE(p->>'gta_numero', '')), '');
    v_doc text := NULLIF(btrim(COALESCE(p->>'documento', '')), '');
    v_km numeric := NULLIF(p->>'km', '')::numeric;
    v_base text := upper(COALESCE(NULLIF(btrim(p->>'base_cobranca'), ''), 'VIAGEM'));
    v_unit numeric := NULLIF(p->>'valor_unitario', '')::numeric;
    v_qtd numeric;
    v_banco uuid := NULLIF(p->>'conta_bancaria_id', '')::uuid;
    v_cp public.lotes_compra%ROWTYPE;
    v_rm public.romaneios%ROWTYPE;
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

    -- PCT-16: compra / embarque de onde o frete nasceu
    IF v_compra IS NOT NULL THEN
        IF v_tipo <> 'COMPRA' THEN
            RAISE EXCEPTION 'Só o frete de compra de animais se liga a uma compra.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO v_cp FROM public.lotes_compra WHERE id = v_compra AND tenant_id = v_t;
        IF NOT FOUND THEN RAISE EXCEPTION 'Compra de animais inválida para este cliente.' USING ERRCODE = '23503'; END IF;
        v_lote := COALESCE(v_lote, v_cp.lote_destino_id);
        v_cabecas := COALESCE(v_cabecas, v_cp.quantidade_cabecas);
        v_gta := COALESCE(v_gta, v_cp.gta_numero, v_cp.gta);
    END IF;
    IF v_rom IS NOT NULL THEN
        IF v_tipo <> 'VENDA' THEN
            RAISE EXCEPTION 'Só o frete de venda de animais se liga a um romaneio de embarque.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO v_rm FROM public.romaneios WHERE id = v_rom AND tenant_id = v_t;
        IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio inválido para este cliente.' USING ERRCODE = '23503'; END IF;
        v_cabecas := COALESCE(v_cabecas, NULLIF(v_rm.animais_qtd, 0));
        v_gta := COALESCE(v_gta, v_rm.gta_numero);
    END IF;
    -- base de cobrança: o total da transportadora é calculado no servidor
    IF v_base NOT IN ('VIAGEM', 'KM', 'CABECA', 'ARROBA') THEN
        RAISE EXCEPTION 'Escolha como a transportadora cobra: por viagem, km, cabeça ou arroba.' USING ERRCODE = '22023';
    END IF;
    IF v_base <> 'VIAGEM' THEN
        v_qtd := CASE v_base WHEN 'KM' THEN v_km WHEN 'CABECA' THEN v_cabecas
                      ELSE v_peso * public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52) / 100.0 / 15.0 END;
        IF COALESCE(v_unit, 0) <= 0 OR COALESCE(v_qtd, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor unitário e %.', CASE v_base WHEN 'KM' THEN 'os km rodados' WHEN 'CABECA' THEN 'as cabeças transportadas'
                ELSE 'o peso da carga (as arrobas saem do peso vivo pelo rendimento de carcaça)' END USING ERRCODE = '22023';
        END IF;
        v_terc := round(v_unit * v_qtd, 2);
    ELSE
        v_unit := NULL;
    END IF;
    -- INT-13: o frete FOB da compra já está no valor dos animais e já gerou a conta da transportadora
    IF v_tipo = 'COMPRA' AND v_terc > 0 THEN
        IF v_compra IS NOT NULL THEN
            IF upper(COALESCE(v_cp.frete_por_conta, '')) = 'FOB' AND COALESCE(v_cp.valor_frete, 0) > 0 THEN
                RAISE EXCEPTION 'FRETE_JA_NA_COMPRA: o frete desta compra (R$ %) já está no custo de aquisição dos animais. Registre aqui só o caminhão próprio, sem valor de transportadora, ou zere o frete na compra.',
                    replace(to_char(v_cp.valor_frete, 'FM9999999990.00'), '.', ',') USING ERRCODE = '22023';
            END IF;
        ELSIF v_id IS NULL AND v_lote IS NOT NULL AND NOT COALESCE((p->>'confirma_outro_frete')::boolean, false)
              AND EXISTS (SELECT 1 FROM public.lotes_compra lc
                           WHERE lc.tenant_id = v_t AND lc.lote_destino_id = v_lote AND upper(COALESCE(lc.frete_por_conta, '')) = 'FOB'
                             AND COALESCE(lc.valor_frete, 0) > 0 AND abs(COALESCE(lc.data_chegada, lc.data_compra) - v_data) <= 30) THEN
            RAISE EXCEPTION 'FRETE_POSSIVEL_DUPLICADO: este lote tem compra recente com frete já lançado na compra. Confirme que este é outro frete.'
                USING ERRCODE = '22023';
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
    IF v_banco IS NOT NULL AND v_terc > 0 THEN
        v_venc_pag := v_data;   -- pago na hora: o título nasce e é baixado na mesma operação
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
    v_fazenda := COALESCE(v_fazenda, v_rm.fazenda_id, v_cp.fazenda_destino_id, v_cp.fazenda_id);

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
                                                    v_metodo, public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro, v_doc, v_data, v_lote);
    ELSIF v_conta_pag IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(v_conta_pag, v_t, 'tirar o valor de transportadora deste frete');
        v_conta_pag := NULL;
    END IF;

    -- conta a receber (prestação a terceiros)
    v_conta_rec := CASE WHEN v_id IS NOT NULL THEN v_old.conta_receber_id END;
    IF v_tipo = 'PRESTACAO' AND v_venc_rec IS NOT NULL THEN
        v_conta_rec := public.fn_frota_recebivel_grava(v_conta_rec, v_t, v_fazenda, v_cli, v_desc, v_cobr, v_venc_rec,
                                                       public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro, v_doc, v_data);
    ELSIF v_conta_rec IS NOT NULL THEN
        PERFORM public.fn_frota_recebivel_remove(v_conta_rec, v_t, 'tirar a cobrança deste frete');
        v_conta_rec := NULL;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.frota_fretes (tenant_id, fazenda_id, tipo, data, origem, destino, lote_id, cabecas, peso_kg,
                                         maquina_id, uso, operador, apontamento_id, transportadora_id, valor_terceiro,
                                         conta_pagar_id, cliente_id, valor_cobrado, conta_receber_id, observacao,
                                         compra_id, romaneio_id, gta_numero, documento, km, base_cobranca, valor_unitario)
        VALUES (v_t, v_fazenda, v_tipo, v_data, v_origem, v_destino, v_lote, v_cabecas, v_peso,
                v_maq, v_uso, v_oper, v_apont, v_transp, v_terc,
                v_conta_pag, v_cli, v_cobr, v_conta_rec, v_obs,
                v_compra, v_rom, v_gta, v_doc, v_km, v_base, v_unit)
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.frota_fretes
           SET fazenda_id = v_fazenda, data = v_data, origem = v_origem, destino = v_destino, lote_id = v_lote,
               cabecas = v_cabecas, peso_kg = v_peso, maquina_id = v_maq, uso = v_uso, operador = v_oper,
               apontamento_id = v_apont, transportadora_id = v_transp, valor_terceiro = v_terc,
               conta_pagar_id = v_conta_pag, cliente_id = v_cli, valor_cobrado = v_cobr,
               conta_receber_id = v_conta_rec, observacao = v_obs,
               compra_id = v_compra, romaneio_id = v_rom, gta_numero = v_gta, documento = v_doc, km = v_km,
               base_cobranca = v_base, valor_unitario = v_unit
         WHERE id = v_id AND tenant_id = v_t;
    END IF;
    IF v_banco IS NOT NULL AND v_conta_pag IS NOT NULL THEN
        PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[v_conta_pag], v_banco, v_data, 0, 0);
    END IF;
    RETURN v_id;
END;
$function$;

-- O caminho inverso: informar frete FOB numa compra que já tem frete de transportadora na Frota.
CREATE OR REPLACE FUNCTION public.fn_compra_frete_unico() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_soma numeric;
BEGIN
    IF upper(COALESCE(NEW.frete_por_conta, '')) = 'FOB' AND COALESCE(NEW.valor_frete, 0) > 0
       AND (NEW.valor_frete IS DISTINCT FROM OLD.valor_frete OR NEW.frete_por_conta IS DISTINCT FROM OLD.frete_por_conta) THEN
        SELECT sum(f.valor_terceiro) INTO v_soma FROM public.frota_fretes f WHERE f.compra_id = NEW.id AND f.valor_terceiro > 0;
        IF v_soma > 0 THEN
            RAISE EXCEPTION 'FRETE_JA_NA_FROTA: o frete desta compra (R$ %) já está lançado em Frota > Fretes. Exclua o frete de lá ou deixe o frete da compra em branco.',
                replace(to_char(v_soma, 'FM9999999990.00'), '.', ',') USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION public.fn_compra_frete_unico() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_compra_frete_unico ON public.lotes_compra;
CREATE TRIGGER trg_compra_frete_unico BEFORE UPDATE OF valor_frete, frete_por_conta ON public.lotes_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_compra_frete_unico();

CREATE OR REPLACE VIEW public.vw_frota_fretes WITH (security_invoker = true) AS
 SELECT f.id,
    f.tenant_id,
    f.fazenda_id,
    f.tipo,
    f.data,
    f.origem,
    f.destino,
    f.lote_id,
    l.nome AS lote_nome,
    f.cabecas,
    f.peso_kg,
    f.maquina_id,
    m.nome AS maquina_nome,
    f.uso,
    f.operador,
    f.transportadora_id,
    COALESCE(NULLIF(btrim(t.fantasia), ''::text), t.nome) AS transportadora_nome,
    f.valor_terceiro,
    COALESCE(a.custo_total, 0::numeric) AS custo_proprio,
    f.valor_terceiro + COALESCE(a.custo_total, 0::numeric) AS custo_total,
    f.cliente_id,
    COALESCE(NULLIF(btrim(c.fantasia), ''::text), c.nome) AS cliente_nome,
    f.valor_cobrado,
        CASE
            WHEN f.tipo = 'PRESTACAO'::text THEN f.valor_cobrado - (f.valor_terceiro + COALESCE(a.custo_total, 0::numeric))
            ELSE NULL::numeric
        END AS margem,
        CASE
            WHEN f.cabecas > 0 THEN round((f.valor_terceiro + COALESCE(a.custo_total, 0::numeric)) / f.cabecas::numeric, 2)
            ELSE NULL::numeric
        END AS custo_por_cabeca,
    f.conta_pagar_id,
    f.conta_receber_id,
    f.apontamento_id,
    f.observacao,
    f.created_at,
    f.compra_id,
    f.romaneio_id,
    f.gta_numero,
    f.documento,
    f.km,
    f.base_cobranca,
    f.valor_unitario,
    CASE WHEN f.compra_id IS NOT NULL THEN 'Compra de ' || to_char(cg.data_compra, 'DD/MM/YYYY') || COALESCE(' · NF ' || NULLIF(btrim(cg.nota_fiscal), ''), '')
         WHEN f.romaneio_id IS NOT NULL THEN 'Romaneio ' || ro.codigo END AS origem_documento,
    -- R$/@: carcaça do acerto quando há; senão o peso da carga pelo rendimento padrão (52%)
    CASE WHEN COALESCE(ro.peso_carcaca_kg, f.peso_kg * 0.52, 0) > 0
         THEN round((f.valor_terceiro + COALESCE(a.custo_total, 0::numeric)) / (COALESCE(ro.peso_carcaca_kg, f.peso_kg * 0.52) / 15.0), 2) END AS custo_por_arroba
   FROM frota_fretes f
     LEFT JOIN frota_apontamentos a ON a.id = f.apontamento_id
     LEFT JOIN maquinas m ON m.id = f.maquina_id
     LEFT JOIN lotes l ON l.id = f.lote_id
     LEFT JOIN parceiros t ON t.id = f.transportadora_id
     LEFT JOIN parceiros c ON c.id = f.cliente_id
     LEFT JOIN lotes_compra cg ON cg.id = f.compra_id
     LEFT JOIN romaneios ro ON ro.id = f.romaneio_id;

-- Registro feito fora da tela: frete ligado a compra FOB não soma de novo no animal.
CREATE OR REPLACE VIEW public.vw_frota_frete_animal WITH (security_invoker = true) AS
 WITH base AS (
         SELECT f.id AS frete_id,
            f.tenant_id,
            f.lote_id,
            f.valor_terceiro
           FROM frota_fretes f
          WHERE (f.tipo = ANY (ARRAY['COMPRA'::text, 'INTERNO'::text])) AND f.lote_id IS NOT NULL AND f.valor_terceiro > 0::numeric
            AND NOT (EXISTS ( SELECT 1 FROM lotes_compra cg
                  WHERE cg.id = f.compra_id AND upper(COALESCE(cg.frete_por_conta, '')) = 'FOB' AND COALESCE(cg.valor_frete, 0) > 0))
        ), presenca AS (
         SELECT DISTINCT b.frete_id,
            b.tenant_id,
            b.lote_id,
            b.valor_terceiro,
            es.animal_id
           FROM base b
             JOIN frota_fretes f ON f.id = b.frete_id
             JOIN vw_frota_estadias_lote es ON es.lote_id = b.lote_id AND es.tenant_id = b.tenant_id AND f.data >= es.ini AND f.data <= es.fim
        )
 SELECT p.tenant_id,
    p.animal_id,
    p.lote_id,
    p.frete_id,
    p.valor_terceiro / count(*) OVER (PARTITION BY p.frete_id)::numeric AS custo_rateado
   FROM presenca p
UNION ALL
 SELECT b.tenant_id,
    a.id AS animal_id,
    b.lote_id,
    b.frete_id,
    b.valor_terceiro / count(*) OVER (PARTITION BY b.frete_id)::numeric AS custo_rateado
   FROM base b
     JOIN animais a ON a.lote_id = b.lote_id AND a.tenant_id = b.tenant_id AND a.deleted_at IS NULL AND (upper(a.status) = ANY (ARRAY['ATIVO'::text, 'QUARENTENA'::text]))
  WHERE NOT (EXISTS ( SELECT 1
           FROM presenca p
          WHERE p.frete_id = b.frete_id));

NOTIFY pgrst, 'reload schema';
