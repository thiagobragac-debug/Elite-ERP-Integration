-- Lote 10 (FRO-05 e FRO-06): o custo do operador chega ao animal uma única vez e o apontamento sem custo é completado.
-- 1) Máquina de km: o custo do operador era km x R$/hora (450 km a R$ 25 = R$ 11.250). Passa a usar as horas do motorista.
-- 2) Rateio da Frota, custo do animal, do pasto, custeio e frete de venda usam a mesma conta: máquina + operador.
-- 3) Se a mão de obra (folha) já é rateada entre os animais, o operador não entra de novo.
-- 4) O apontamento lançado sem custo é preenchido quando a máquina ganha custo medido ou de referência; mês fechado não muda
--    e uma linha recusada não derruba as outras (a rotina mensal roda para todos os clientes de uma vez).
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_frota_apontamento_custo_operador()', '8243f1bffbd2fca3bf924a1d4357cd05'),
    ('public.fn_frota_recalcular_referencia()', '4cff4efec9a8b519e0c748bb707c5152'),
    ('public.fn_frota_referencia_preenche()', '5b392e19195a87932edb0b236640dce1'),
    ('public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid)', '014b694ea14ed8a78160ba5696b7b31f'),
    ('public.frota_frete_salvar(jsonb)', '8de034ae26b7a538f4c999bd352e92d6')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

alter table public.frota_apontamentos add column if not exists horas_operador numeric;
comment on column public.frota_apontamentos.horas_operador is
  'Horas do operador/motorista. Em máquina de km é o que calcula a mão de obra; em máquina de hora, vazio = as horas da máquina.';
alter table public.frota_apontamentos drop constraint if exists frota_apontamentos_horas_operador_chk;
alter table public.frota_apontamentos add constraint frota_apontamentos_horas_operador_chk check (horas_operador is null or horas_operador >= 0);

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_custo_operador()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ch numeric;
    v_km boolean;
BEGIN
    IF NEW.horas_operador > 24 AND COALESCE(NEW.observacao, '') <> 'Gerado pelo frete' THEN
        RAISE EXCEPTION 'As horas do operador não passam de 24 num dia.' USING ERRCODE = '22023';
    END IF;
    -- o custo fica gravado: só muda quando mudam as horas, o uso ou o operador
    IF TG_OP = 'UPDATE' AND NEW.uso IS NOT DISTINCT FROM OLD.uso AND NEW.operador IS NOT DISTINCT FROM OLD.operador
       AND NEW.horas_operador IS NOT DISTINCT FROM OLD.horas_operador THEN
        RETURN NEW;
    END IF;
    SELECT o.custo_hora INTO v_ch FROM public.frota_operadores o
     WHERE o.tenant_id = NEW.tenant_id AND NEW.operador IS NOT NULL AND lower(btrim(o.nome)) = lower(btrim(NEW.operador))
     ORDER BY o.ativo DESC, o.created_at DESC LIMIT 1;
    SELECT public.fn_maquina_usa_km(m.tipo_medidor) INTO v_km FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    NEW.custo_operador := round(COALESCE(NEW.horas_operador, CASE WHEN v_km THEN 0 ELSE NEW.uso END, 0) * COALESCE(v_ch, 0), 2);
    RETURN NEW;
END;
$function$;

-- Roda depois da validação, que recalcula o uso pelo medidor (o nome vem depois de tg_frota_apontamento_valida).
drop trigger if exists tg_frota_apontamento_custo_operador on public.frota_apontamentos;
drop trigger if exists tg_frota_apontamento_valor_operador on public.frota_apontamentos;
create trigger tg_frota_apontamento_valor_operador before insert or update on public.frota_apontamentos
  for each row execute function public.fn_frota_apontamento_custo_operador();

-- Clientes que já dividem a folha entre os animais (categoria de mão de obra marcada para rateio no custeio).
create or replace view public.vw_frota_folha_rateada with (security_invoker = true) as
 select distinct k.tenant_id
   from public.categorias_sistema k
  where k.is_custeio_rateio and k.tenant_id is not null
    and lower(k.nome) ~ '(m[aã]o[ -]de[ -]obra|sal[aá]rio|folha|pessoal|funcion[aá]rio|trabalhista)';
revoke all on public.vw_frota_folha_rateada from public, anon;
grant select on public.vw_frota_folha_rateada to authenticated, service_role;

create or replace view public.vw_frota_rateio with (security_invoker = true) as
 SELECT a.tenant_id,
    a.fazenda_id,
    date_trunc('month'::text, a.data::timestamp with time zone)::date AS mes,
        CASE
            WHEN a.lote_id IS NOT NULL THEN 'LOTE'::text
            WHEN a.pasto_id IS NOT NULL THEN 'PASTO'::text
            ELSE 'SEM_DESTINO'::text
        END AS destino_tipo,
    COALESCE(a.lote_id, a.pasto_id) AS destino_id,
    COALESCE(l.nome, p.nome, 'Sem pasto ou lote'::text) AS destino_nome,
    count(*) AS apontamentos,
    sum(a.uso) FILTER (WHERE NOT fn_maquina_usa_km(m.tipo_medidor)) AS horas,
    sum(a.uso) FILTER (WHERE fn_maquina_usa_km(m.tipo_medidor)) AS km,
    COALESCE(sum(a.custo_total), 0::numeric) + COALESCE(sum(a.custo_operador) FILTER (WHERE fr.tenant_id IS NULL), 0::numeric) AS custo,
    count(*) FILTER (WHERE a.custo_total IS NULL) AS sem_custo
   FROM frota_apontamentos a
     JOIN maquinas m ON m.id = a.maquina_id
     LEFT JOIN vw_frota_folha_rateada fr ON fr.tenant_id = a.tenant_id
     LEFT JOIN lotes l ON l.id = a.lote_id
     LEFT JOIN pastos p ON p.id = a.pasto_id AND a.lote_id IS NULL
  GROUP BY a.tenant_id, a.fazenda_id, (date_trunc('month'::text, a.data::timestamp with time zone)::date), (
        CASE
            WHEN a.lote_id IS NOT NULL THEN 'LOTE'::text
            WHEN a.pasto_id IS NOT NULL THEN 'PASTO'::text
            ELSE 'SEM_DESTINO'::text
        END), (COALESCE(a.lote_id, a.pasto_id)), (COALESCE(l.nome, p.nome, 'Sem pasto ou lote'::text));

create or replace view public.vw_frota_maquinario_animal with (security_invoker = true) as
 WITH ev_in AS (
         SELECT h.animal_id,
            h.lote_destino_id AS lote_id,
            (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text)::date AS ini
           FROM historico_movimentacao_animal h
          WHERE h.lote_destino_id IS NOT NULL
        ), ev_out AS (
         SELECT h.animal_id,
            h.lote_origem_id AS lote_id,
            (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text)::date AS d
           FROM historico_movimentacao_animal h
          WHERE h.lote_origem_id IS NOT NULL
        ), estadias AS (
         SELECT a.tenant_id,
            a.id AS animal_id,
            e.lote_id,
            e.ini,
            COALESCE(( SELECT min(o.d) AS min
                   FROM ev_out o
                  WHERE o.animal_id = e.animal_id AND o.lote_id = e.lote_id AND o.d >= e.ini),
                CASE
                    WHEN a.lote_id = e.lote_id THEN COALESCE(a.baixa_data, timezone('America/Sao_Paulo'::text, now())::date)
                    ELSE COALESCE(a.baixa_data, e.ini)
                END) AS fim
           FROM ev_in e
             JOIN animais a ON a.id = e.animal_id
          WHERE a.deleted_at IS NULL
        UNION ALL
         SELECT a.tenant_id,
            a.id,
            o.lote_id,
            (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date AS timezone,
            o.d
           FROM ev_out o
             JOIN animais a ON a.id = o.animal_id
          WHERE a.deleted_at IS NULL AND NOT (EXISTS ( SELECT 1
                   FROM ev_in e
                  WHERE e.animal_id = o.animal_id AND e.lote_id = o.lote_id AND e.ini <= o.d))
        UNION ALL
         SELECT a.tenant_id,
            a.id,
            a.lote_id,
            (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date AS timezone,
            COALESCE(a.baixa_data, timezone('America/Sao_Paulo'::text, now())::date) AS "coalesce"
           FROM animais a
          WHERE a.deleted_at IS NULL AND a.lote_id IS NOT NULL AND NOT (EXISTS ( SELECT 1
                   FROM ev_in e
                  WHERE e.animal_id = a.id AND e.lote_id = a.lote_id))
        ), presenca AS (
         SELECT DISTINCT ap.id AS apontamento_id,
            ap.tenant_id,
            ap.lote_id,
            (COALESCE(ap.custo_total, 0::numeric) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0::numeric END) AS custo_total,
            es.animal_id
           FROM frota_apontamentos ap
             JOIN estadias es ON es.lote_id = ap.lote_id AND es.tenant_id = ap.tenant_id AND ap.data >= es.ini AND ap.data <= es.fim
             LEFT JOIN vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
          WHERE ap.lote_id IS NOT NULL AND (ap.custo_total IS NOT NULL OR ap.custo_operador > 0::numeric)
        )
 SELECT p.tenant_id,
    p.animal_id,
    p.lote_id,
    p.apontamento_id,
    p.custo_total / count(*) OVER (PARTITION BY p.apontamento_id)::numeric AS custo_rateado
   FROM presenca p
UNION ALL
 SELECT ap.tenant_id,
    a.id AS animal_id,
    ap.lote_id,
    ap.id AS apontamento_id,
    (COALESCE(ap.custo_total, 0::numeric) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0::numeric END) / count(*) OVER (PARTITION BY ap.id)::numeric AS custo_rateado
   FROM frota_apontamentos ap
     JOIN animais a ON a.lote_id = ap.lote_id AND a.tenant_id = ap.tenant_id AND a.deleted_at IS NULL AND (upper(a.status) = ANY (ARRAY['ATIVO'::text, 'QUARENTENA'::text]))
     LEFT JOIN vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
  WHERE ap.lote_id IS NOT NULL AND (ap.custo_total IS NOT NULL OR ap.custo_operador > 0::numeric) AND NOT (EXISTS ( SELECT 1
           FROM presenca p
          WHERE p.apontamento_id = ap.id));

create or replace view public.vw_pasto_maquinario_animal with (security_invoker = true) as
 WITH ap AS (
         SELECT a.id,
            a.tenant_id,
            a.pasto_id,
            a.data,
            (COALESCE(a.custo_total, 0::numeric) + CASE WHEN fr.tenant_id IS NULL THEN a.custo_operador ELSE 0::numeric END) AS custo_total,
            fn_pecuaria_parametro(a.tenant_id, 'diasDiferimentoPasto'::text, 30::numeric, 1095::numeric, 365::numeric, a.fazenda_id)::integer AS dias
           FROM frota_apontamentos a
             LEFT JOIN vw_frota_folha_rateada fr ON fr.tenant_id = a.tenant_id
          WHERE a.pasto_id IS NOT NULL AND a.lote_id IS NULL AND (COALESCE(a.custo_total, 0::numeric) + CASE WHEN fr.tenant_id IS NULL THEN a.custo_operador ELSE 0::numeric END) > 0::numeric
        ), cd AS (
         SELECT ap.id AS apontamento_id,
            ap.tenant_id,
            ap.custo_total,
            es.animal_id,
            GREATEST(0, LEAST(es.fim, ap.data + ap.dias - 1) - GREATEST(es.ini, ap.data) + 1) AS dias_animal
           FROM ap
             JOIN vw_pasto_estadias es ON es.pasto_id = ap.pasto_id AND es.tenant_id = ap.tenant_id
          WHERE es.ini <= (ap.data + ap.dias - 1) AND es.fim >= ap.data
        )
 SELECT tenant_id,
    animal_id,
    apontamento_id,
    custo_total * dias_animal::numeric / NULLIF(sum(dias_animal) OVER (PARTITION BY apontamento_id), 0::numeric) AS custo_rateado
   FROM ( SELECT cd.apontamento_id,
            cd.tenant_id,
            cd.custo_total,
            cd.animal_id,
            sum(cd.dias_animal) AS dias_animal
           FROM cd
          WHERE cd.dias_animal > 0
          GROUP BY cd.apontamento_id, cd.tenant_id, cd.custo_total, cd.animal_id) c;

create or replace view public.vw_frota_cpv_vendidos with (security_invoker = true) as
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
            sum(f.valor_terceiro + COALESCE(COALESCE(ap.custo_total, 0::numeric) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0::numeric END, 0::numeric)) AS frete_venda_terceiro
           FROM frota_fretes f
             LEFT JOIN frota_apontamentos ap ON ap.id = f.apontamento_id
             LEFT JOIN vw_frota_folha_rateada fr ON fr.tenant_id = f.tenant_id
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
     FULL JOIN venda_mes v ON v.tenant_id = a.tenant_id AND v.mes = a.mes;

-- Frete: o custo próprio da viagem é caminhão + motorista (margem da prestação e custo por cabeça).
create or replace view public.vw_frota_fretes with (security_invoker = true) as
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
    (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric)) AS custo_proprio,
    f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric)) AS custo_total,
    f.cliente_id,
    COALESCE(NULLIF(btrim(c.fantasia), ''::text), c.nome) AS cliente_nome,
    f.valor_cobrado,
        CASE
            WHEN f.tipo = 'PRESTACAO'::text THEN f.valor_cobrado - (f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric)))
            ELSE NULL::numeric
        END AS margem,
        CASE
            WHEN f.cabecas > 0 THEN round((f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric))) / f.cabecas::numeric, 2)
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
        CASE
            WHEN f.compra_id IS NOT NULL THEN ('Compra de '::text || to_char(cg.data_compra::timestamp with time zone, 'DD/MM/YYYY'::text)) || COALESCE(' · NF '::text || NULLIF(btrim(cg.nota_fiscal), ''::text), ''::text)
            WHEN f.romaneio_id IS NOT NULL THEN 'Romaneio '::text || ro.codigo
            ELSE NULL::text
        END AS origem_documento,
        CASE
            WHEN COALESCE(ro.peso_carcaca_kg, f.peso_kg * 0.52, 0::numeric) > 0::numeric THEN round((f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric))) / (COALESCE(ro.peso_carcaca_kg, f.peso_kg * 0.52) / 15.0), 2)
            ELSE NULL::numeric
        END AS custo_por_arroba,
    a.horas_operador
   FROM frota_fretes f
     LEFT JOIN frota_apontamentos a ON a.id = f.apontamento_id
     LEFT JOIN maquinas m ON m.id = f.maquina_id
     LEFT JOIN lotes l ON l.id = f.lote_id
     LEFT JOIN parceiros t ON t.id = f.transportadora_id
     LEFT JOIN parceiros c ON c.id = f.cliente_id
     LEFT JOIN lotes_compra cg ON cg.id = f.compra_id
     LEFT JOIN romaneios ro ON ro.id = f.romaneio_id;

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
    v_horas numeric := NULLIF(p->>'horas_operador', '')::numeric;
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
                   SET data = v_data, uso = v_uso, atividade = v_desc, lote_id = v_lote_apont, operador = v_oper,
                       horas_operador = CASE WHEN p ? 'horas_operador' THEN v_horas ELSE horas_operador END
                 WHERE id = v_old.apontamento_id;
                v_apont := v_old.apontamento_id;
            END IF;
        END IF;
        IF v_apont IS NULL THEN
            INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador, horas_operador, observacao)
            VALUES (v_t, v_maq, v_data, v_uso, v_desc, v_lote_apont, v_oper, v_horas, 'Gerado pelo frete')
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

CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_pfixo NUMERIC;
    v_sem BOOLEAN;
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_pfixo := public.fn_pecuaria_parametro(v_auth_tenant, 'custoFixoCabDia', 0, 1000, 0);
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), v_pfixo, 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- BOV-A-02: rendimento da fazenda do animal (senão o da organização, senão 52)
               public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52, a.fazenda_id) AS rc,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               COALESCE(l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365), false) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - COALESCE(a.data_entrada, a.data_nascimento, a.created_at::date)), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, rc, (peso * rc / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    eng AS (
        -- BOV-A-03: o custo da @ em estoque é só do gado de engorda
        SELECT * FROM base WHERE engorda
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL AND ac.engorda)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_calc(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   p_fazenda_id) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM eng), 0),
        'base_engorda',      true,
        'custo_cabeca_cria', (SELECT round(AVG(custo), 2) FROM base WHERE NOT engorda),
        'animais_cria',      (SELECT COUNT(*) FROM base WHERE NOT engorda),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM eng), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM eng), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM eng),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(COALESCE(ap.custo_total, 0) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0 END)
                                                          FROM public.frota_apontamentos ap
                                                          LEFT JOIN public.vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'cabeca_dias',       (SELECT round(cd, 0) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    COALESCE((SELECT round(SUM(peso * rc) / NULLIF(SUM(peso), 0), 1) FROM eng), v_rend),
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- Completa o custo do apontamento que nasceu sem custo ou com custo estimado. Linha a linha: mês fechado e linha recusada
-- são contados e pulados, em vez de desfazer tudo.
create or replace function public.fn_frota_aplicar_custo(p_tenant uuid, p_fazenda uuid, p_maquina uuid, p_operador boolean default false)
 returns jsonb
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
declare
  r record;
  v_ok int := 0; v_fechado int := 0; v_sem_base int := 0; v_recusado int := 0;
  v_unit numeric; v_origem text; v_oper numeric;
begin
  for r in
    with ap as materialized (
      select a.id, a.tenant_id, a.fazenda_id, a.maquina_id, a.data, a.custo_unitario, a.custo_origem, a.custo_operador,
             (a.custo_origem = 'REFERENCIA' or (a.custo_unitario is null and a.custo_origem is null)) as falta_maquina,
             case when p_operador and a.custo_operador = 0 and a.operador is not null then
               round(coalesce(a.horas_operador, case when public.fn_maquina_usa_km(m.tipo_medidor) then 0 else a.uso end)
                 * coalesce((select o.custo_hora from public.frota_operadores o
                              where o.tenant_id = a.tenant_id and lower(btrim(o.nome)) = lower(btrim(a.operador))
                              order by o.ativo desc, o.created_at desc limit 1), 0), 2)
             end as operador
        from public.frota_apontamentos a join public.maquinas m on m.id = a.maquina_id
       where (p_tenant is null or a.tenant_id = p_tenant) and (p_fazenda is null or a.fazenda_id = p_fazenda)
         and (p_maquina is null or a.maquina_id = p_maquina)
    ), maq as materialized (
      select x.maquina_id, (select c.custo_por_unidade from public.vw_frota_custo_maquina c where c.maquina_id = x.maquina_id) as medido,
             (select q.custo_hora_referencia from public.maquinas q where q.id = x.maquina_id) as referencia
        from (select distinct ap.maquina_id from ap where ap.falta_maquina) x
    )
    select ap.*, maq.medido, maq.referencia from ap left join maq on maq.maquina_id = ap.maquina_id and ap.falta_maquina
     where ap.falta_maquina or ap.operador > 0
     order by ap.data, ap.id
  loop
    v_unit := r.custo_unitario; v_origem := r.custo_origem;
    v_oper := case when r.operador > 0 then r.operador else r.custo_operador end;
    if r.falta_maquina then
      if r.medido is not null then v_unit := r.medido; v_origem := 'MEDIDO';
      elsif r.referencia is not null then v_unit := r.referencia; v_origem := 'REFERENCIA';
      elsif r.custo_unitario is null then v_sem_base := v_sem_base + 1;
      end if;
    end if;
    if v_unit is not distinct from r.custo_unitario and v_origem is not distinct from r.custo_origem and v_oper = r.custo_operador then
      continue;
    end if;
    if not public.fn_periodo_contabil_aberto(r.tenant_id, r.fazenda_id, r.data) then
      v_fechado := v_fechado + 1;
      continue;
    end if;
    begin
      update public.frota_apontamentos set custo_unitario = v_unit, custo_origem = v_origem, custo_operador = v_oper where id = r.id;
      v_ok := v_ok + 1;
    exception when others then
      v_recusado := v_recusado + 1;
    end;
  end loop;
  return jsonb_build_object('atualizados', v_ok, 'mes_fechado', v_fechado, 'sem_base', v_sem_base, 'recusados', v_recusado);
end
$function$;
revoke all on function public.fn_frota_aplicar_custo(uuid, uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.fn_frota_aplicar_custo(uuid, uuid, uuid, boolean) to service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_recalcular_referencia()
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT (public.fn_frota_aplicar_custo(NULL, NULL, NULL) ->> 'atualizados')::integer;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_referencia_preenche()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    -- mês fechado fica como está e não impede salvar o cadastro da máquina
    IF NEW.custo_hora_referencia IS NOT NULL THEN
        PERFORM public.fn_frota_aplicar_custo(NEW.tenant_id, NULL, NEW.id);
    END IF;
    RETURN NEW;
END $function$;

-- Botão "Recalcular apontamentos sem custo" da tela.
create or replace function public.frota_recalcular_sem_custo(p_fazenda uuid default null)
 returns jsonb
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
declare v_t uuid := auth_helpers.get_tenant_efetivo();
begin
  if v_t is null or auth.uid() is null or not public.fn_pode_modulo('frota', 'write') then
    raise exception 'Acesso Negado: seu perfil não pode alterar apontamentos da Frota.' using errcode = '42501';
  end if;
  return public.fn_frota_aplicar_custo(v_t, auth_helpers.fazenda_efetiva(p_fazenda), null, true);
end
$function$;
revoke all on function public.frota_recalcular_sem_custo(uuid) from public, anon;
grant execute on function public.frota_recalcular_sem_custo(uuid) to authenticated, service_role;
