-- Lote 10 (FRO-07, FRO-08 e FRO-14): horas paradas de verdade, bomba com o comboio e ordem de serviço que atravessa o mês.
-- 1) Só conta como parada a máquina que está na oficina, aguardando peça ou bloqueada pelo checklist. OS aberta com a máquina
--    trabalhando não derruba a disponibilidade; preventiva passa a contar; duas OS na mesma máquina não somam em dobro.
-- 2) A conferência da bomba soma também o diesel transferido para o comboio e as requisições, e mostra a composição.
-- 3) O custo da OS pertence ao mês em que ela é concluída (em aberto, ao mês corrente). OS iniciada num mês já fechado
--    pode receber peça e ser concluída no mês seguinte; OS concluída em mês fechado continua protegida.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_manutencao_frota_normaliza()', 'da549727101ed3cdcc8ea2508dce0c0e'),
    ('public.frota_indicadores(uuid,uuid,date,date)', '5841aadf31b29a55052be7ce4d4c4086'),
    ('public.frota_liberar_maquina(uuid,text)', '7526249d45f773c7d409d1be050ef9f5')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

create or replace function public.fn_frota_os_competencia(p_inicio date, p_fim timestamptz)
 returns date language sql stable
as $function$
  select case when p_fim is not null then (p_fim at time zone 'America/Sao_Paulo')::date
              else greatest(p_inicio, (now() at time zone 'America/Sao_Paulo')::date) end;
$function$;
revoke all on function public.fn_frota_os_competencia(date, timestamptz) from public, anon;
grant execute on function public.fn_frota_os_competencia(date, timestamptz) to authenticated, service_role;

-- Mês fechado: vigia o mês em que o custo da OS aparece, não o mês em que ela foi aberta.
create or replace function public.fn_frota_os_periodo_contabil()
 returns trigger
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'UPDATE' and new.custo is not distinct from old.custo and new.custo_pecas_externas is not distinct from old.custo_pecas_externas
     and new.custo_mao_obra is not distinct from old.custo_mao_obra and new.custo_pecas_estoque is not distinct from old.custo_pecas_estoque
     and new.data_fim is not distinct from old.data_fim and new.maquina_id = old.maquina_id
     and (new.status = 'cancelled') = (old.status = 'cancelled') then
    return new;
  end if;
  -- o custo que já estava num mês (OS concluída) só sai de lá com o mês aberto
  if tg_op in ('UPDATE', 'DELETE') and old.status = 'completed' then
    perform public.fn_periodo_contabil_exigir(old.tenant_id, old.fazenda_id, public.fn_frota_os_competencia(old.data_inicio, old.data_fim));
  end if;
  if tg_op in ('INSERT', 'UPDATE') and new.status = 'completed' then
    perform public.fn_periodo_contabil_exigir(new.tenant_id, new.fazenda_id, public.fn_frota_os_competencia(new.data_inicio, new.data_fim));
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;
revoke all on function public.fn_frota_os_periodo_contabil() from public, anon, authenticated;
drop trigger if exists trg_periodo_contabil_manutencao_frota on public.manutencao_frota;
create trigger trg_periodo_contabil_manutencao_frota before insert or delete or update on public.manutencao_frota
  for each row execute function public.fn_frota_os_periodo_contabil();

CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_normaliza()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_entrou boolean;
    v_fim timestamptz;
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
    IF NEW.valor_medidor IS NOT NULL AND NEW.valor_medidor < 0 THEN
        RAISE EXCEPTION 'A leitura do medidor não pode ser negativa.' USING ERRCODE = '22023';
    END IF;

    -- ── custo: três parcelas; o total é sempre a soma ──
    IF TG_OP = 'INSERT' THEN
        NEW.custo_pecas_estoque := 0;   -- nasce sem peças; quem soma é o gatilho dos itens
        IF NEW.custo_pecas_externas IS NULL AND NEW.custo_mao_obra IS NULL THEN
            NEW.custo_pecas_externas := COALESCE(NEW.custo, 0);   -- quem informa só o total
        END IF;
    ELSE
        -- a parcela do estoque só muda pelo gatilho dos itens (comando interno)
        IF pg_trigger_depth() = 1 THEN
            NEW.custo_pecas_estoque := OLD.custo_pecas_estoque;
        END IF;
        -- quem altera só o total: a diferença vai para a parcela de fora
        IF NEW.custo IS DISTINCT FROM OLD.custo
           AND NEW.custo_pecas_externas IS NOT DISTINCT FROM OLD.custo_pecas_externas
           AND NEW.custo_mao_obra IS NOT DISTINCT FROM OLD.custo_mao_obra
           AND NEW.custo_mao_obra_propria IS NOT DISTINCT FROM OLD.custo_mao_obra_propria
           AND NEW.custo_pecas_estoque IS NOT DISTINCT FROM OLD.custo_pecas_estoque THEN
            NEW.custo_pecas_externas := GREATEST(
                COALESCE(NEW.custo, 0) - COALESCE(NEW.custo_mao_obra, 0) - COALESCE(NEW.custo_mao_obra_propria, 0) - COALESCE(NEW.custo_pecas_estoque, 0), 0);
        END IF;
    END IF;
    NEW.custo_pecas_externas := COALESCE(NEW.custo_pecas_externas, 0);
    NEW.custo_mao_obra := COALESCE(NEW.custo_mao_obra, 0);
    NEW.custo_pecas_estoque := COALESCE(NEW.custo_pecas_estoque, 0);
    -- PCT-36c (FRO-15): mao de obra da fazenda = horas x valor/hora; nao gera titulo a pagar
    IF COALESCE(NEW.mao_obra_propria_horas, 0) < 0 OR COALESCE(NEW.mao_obra_propria_valor_hora, 0) < 0 THEN
        RAISE EXCEPTION 'As horas e o valor/hora da mão de obra própria não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF NEW.mao_obra_propria_horas IS NOT NULL OR NEW.mao_obra_propria_valor_hora IS NOT NULL THEN
        NEW.custo_mao_obra_propria := round(COALESCE(NEW.mao_obra_propria_horas, 0) * COALESCE(NEW.mao_obra_propria_valor_hora, 0), 2);
    END IF;
    NEW.custo_mao_obra_propria := COALESCE(NEW.custo_mao_obra_propria, 0);
    IF NEW.parada_inicio IS NOT NULL AND NEW.parada_fim IS NOT NULL AND NEW.parada_fim < NEW.parada_inicio THEN
        RAISE EXCEPTION 'O fim da parada não pode ser antes do início.' USING ERRCODE = '22023';
    END IF;
    IF NEW.custo_pecas_externas < 0 OR NEW.custo_mao_obra < 0 OR COALESCE(NEW.custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo da ordem de serviço não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    NEW.custo := NEW.custo_pecas_estoque + NEW.custo_pecas_externas + NEW.custo_mao_obra + NEW.custo_mao_obra_propria;

    IF NEW.status = 'completed' THEN
        -- PCT-36 (FRO-13): quem conclui informa o responsável; preventiva concluída zera a contagem
        -- do plano com a leitura do medidor, então a leitura é obrigatória. Só na passagem para
        -- "concluída" (OS já concluída continua editável).
        IF TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed' THEN
            IF NULLIF(btrim(COALESCE(NEW.responsavel, '')), '') IS NULL THEN
                RAISE EXCEPTION 'Informe o responsável pela conclusão da ordem de serviço.' USING ERRCODE = '22023';
            END IF;
            IF NEW.tipo = 'preventiva' AND NEW.valor_medidor IS NULL THEN
                RAISE EXCEPTION 'Informe a leitura do horímetro/hodômetro para concluir a manutenção preventiva.' USING ERRCODE = '22023';
            END IF;
        END IF;
        NEW.data_fim := COALESCE(NEW.data_fim, now());
        IF NEW.data_fim::date < NEW.data_inicio THEN
            RAISE EXCEPTION 'A data de conclusão (%) não pode ser anterior à data de início (%).',
                to_char(NEW.data_fim, 'DD/MM/YYYY'), to_char(NEW.data_inicio, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    ELSE
        NEW.data_fim := NULL;   -- OS reaberta ou cancelada não tem data de conclusão
    END IF;

    -- FRO-07: a parada começa quando a máquina vai para a oficina (ou é bloqueada pelo checklist) e termina na conclusão.
    -- Horário informado à mão vale sempre; aqui só se preenche o que está vazio.
    IF NEW.status IN ('in_progress', 'waiting_parts') OR (TG_OP = 'INSERT' AND NEW.status = 'open' AND NEW.tipo = 'corretiva'
         AND NEW.checklist_id IS NOT NULL AND public.fn_pecuaria_parametro(NEW.tenant_id, 'frotaChecklistBloqueia', 0, 1, 1) >= 1) THEN
        v_entrou := TG_OP = 'INSERT' OR OLD.status NOT IN ('in_progress', 'waiting_parts');
        IF v_entrou AND NEW.parada_inicio IS NULL THEN
            NEW.parada_inicio := CASE
                WHEN TG_OP = 'INSERT' AND NEW.data_inicio < (now() AT TIME ZONE 'America/Sao_Paulo')::date
                    THEN NEW.data_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo'
                ELSE now() END;
        END IF;
        -- voltou para a oficina: a parada segue aberta
        IF v_entrou AND TG_OP = 'UPDATE' AND NEW.parada_fim IS NOT DISTINCT FROM OLD.parada_fim THEN
            NEW.parada_fim := NULL;
        END IF;
    ELSIF TG_OP = 'UPDATE' AND NEW.status = 'open' AND OLD.status IN ('in_progress', 'waiting_parts') AND NEW.parada_fim IS NULL THEN
        NEW.parada_fim := GREATEST(now(), NEW.parada_inicio);   -- saiu da oficina sem concluir: voltou a trabalhar
    ELSIF NEW.status = 'completed' AND NEW.parada_inicio IS NOT NULL AND NEW.parada_fim IS NULL THEN
        v_fim := CASE WHEN (NEW.data_fim AT TIME ZONE 'America/Sao_Paulo')::date = (now() AT TIME ZONE 'America/Sao_Paulo')::date
                      THEN now() ELSE NEW.data_fim END;
        IF NEW.parada_inicio > v_fim THEN   -- concluída com data anterior à entrada registrada pelo sistema
            NEW.parada_inicio := LEAST(NEW.data_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo', v_fim);
        END IF;
        NEW.parada_fim := v_fim;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.frota_liberar_maquina(p_maquina uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_m record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode liberar máquina bloqueada.' USING ERRCODE = '42501';
    END IF;
    SELECT m.id, m.tenant_id, m.fazenda_id, m.nome, m.status INTO v_m
      FROM public.maquinas m WHERE m.id = p_maquina FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_m.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_m.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: máquina de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_m.status <> 'broken' THEN
        RAISE EXCEPTION 'A máquina "%" não está bloqueada (situação atual: %).', v_m.nome, v_m.status USING ERRCODE = '22023';
    END IF;
    IF NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Informe o motivo da liberação (quem autorizou e por quê).' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.frota_liberacoes (tenant_id, fazenda_id, maquina_id, motivo)
    VALUES (v_m.tenant_id, v_m.fazenda_id, v_m.id, btrim(p_motivo));
    UPDATE public.maquinas SET status = 'active' WHERE id = v_m.id;
    -- liberada: a parada do checklist termina agora, mesmo com a OS ainda aberta
    UPDATE public.manutencao_frota o SET parada_fim = GREATEST(now(), o.parada_inicio)
     WHERE o.maquina_id = v_m.id AND o.status = 'open' AND o.parada_inicio IS NOT NULL AND o.parada_fim IS NULL;
    RETURN jsonb_build_object('success', true);
END;
$function$;

-- A leitura anotada na conclusão da OS é do dia da conclusão, não do dia em que a OS foi aberta.
create or replace view public.vw_frota_leituras with (security_invoker = true) as
 select maquina_id, data, valor_medidor, created_at from public.abastecimentos where valor_medidor > 0
union all
 select maquina_id, coalesce((data_fim at time zone 'America/Sao_Paulo')::date, data_inicio) as data, valor_medidor, created_at from public.manutencao_frota
  where valor_medidor > 0 and status <> 'cancelled'
union all
 select maquina_id, data, leitura_medidor as valor_medidor, created_at from public.frota_checklists
  where leitura_medidor > 0 and not leitura_suspeita
union all
 select maquina_id, data, medidor_inicial as valor_medidor, created_at from public.frota_apontamentos where medidor_inicial > 0
union all
 select maquina_id, data, medidor_final as valor_medidor, created_at from public.frota_apontamentos where medidor_final > 0;

create or replace view public.vw_frota_custo_maquina with (security_invoker = true) as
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
                   FROM vw_frota_leituras a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)) n
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM vw_frota_leituras a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
                  ORDER BY a.data, a.valor_medidor, a.created_at
                 LIMIT 1) i ON true
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM vw_frota_leituras a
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
                      WHERE o.maquina_id = e.maquina_id AND o.status <> 'cancelled'::text AND fn_frota_os_competencia(o.data_inicio, o.data_fim) > e.t0 AND fn_frota_os_competencia(o.data_inicio, o.data_fim) <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS manutencao,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(s.quantidade * COALESCE(s.custo_unitario, 0::numeric)) AS sum
                       FROM movimentacoes_estoque s
                      WHERE s.maquina_id = e.maquina_id AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL AND COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text AND NOT (EXISTS ( SELECT 1
                               FROM movimentacoes_estoque x
                              WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:'::text || s.id::text))) AND s.data_movimentacao > e.t0 AND s.data_movimentacao <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS insumos,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(COALESCE(cp.valor_original, cp.valor_total)) AS sum
                       FROM contas_pagar cp
                      WHERE cp.maquina_id = e.maquina_id AND upper(COALESCE(cp.status, ''::text)) <> 'CANCELADO'::text AND fn_titulo_competencia(cp.data_emissao, cp.created_at) > e.t0 AND fn_titulo_competencia(cp.data_emissao, cp.created_at) <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS despesas,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT
                            CASE
                                WHEN (EXISTS ( SELECT 1
                                   FROM contas_pagar c2
                                  WHERE c2.maquina_id = q.id AND upper(COALESCE(c2.status, ''::text)) <> 'CANCELADO'::text AND fn_titulo_competencia(c2.data_emissao, c2.created_at) > e.t0 AND fn_titulo_competencia(c2.data_emissao, c2.created_at) <= e.t1)) THEN 0::numeric
                                ELSE COALESCE(q.aluguel_mensal, 0::numeric) * (e.t1 - e.t0)::numeric / 30.4
                            END + COALESCE(q.valor_compra, 0::numeric) * (1::numeric + COALESCE(e.residual_pct, 0::numeric) / 100.0) / 2::numeric * COALESCE(q.taxa_juros_aa, 0::numeric) / 100.0 * (e.t1 - e.t0)::numeric / 365.0
                       FROM maquinas q
                      WHERE q.id = e.maquina_id), 0::numeric)
                    ELSE 0::numeric
                END AS outros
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
            c.despesas,
            c.outros,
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
    round(combustivel + manutencao + insumos + despesas + outros + deprec, 2) AS custo_total,
    leituras,
        CASE
            WHEN leituras >= 2 AND COALESCE(uso_trecho, 0::numeric) > 0::numeric THEN uso_trecho
            ELSE NULL::numeric
        END AS uso,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos + despesas + outros + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_por_unidade,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos + despesas + outros) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_variavel_por_unidade,
        CASE
            WHEN motivo IS NULL AND NOT usa_km THEN round((combustivel + manutencao + insumos + despesas + outros + deprec) / uso_trecho, 2)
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
    round(insumos, 2) AS insumos_estoque,
    round(despesas, 2) AS despesas_notas,
        CASE
            WHEN motivo IS NULL AND litros > 0::numeric THEN round(litros / uso_trecho, 2)
            ELSE NULL::numeric
        END AS consumo_intervalo,
    round(outros, 2) AS aluguel_juros
   FROM fin f;

create or replace view public.vw_frota_custo_realizado with (security_invoker = true) as
 WITH x AS (
         SELECT c.maquina_id,
            c.tenant_id,
            c.fazenda_id,
            c.maquina_nome,
            c.maquina_status,
            c.usa_km,
            c.uso,
            c.custo_por_unidade,
            c.motivo_sem_custo,
            c.depreciacao,
            COALESCE(( SELECT sum(a.valor_total) AS sum
                   FROM abastecimentos a
                  WHERE a.maquina_id = c.maquina_id AND a.data > (h.d - 365) AND a.data <= h.d), 0::numeric) AS combustivel,
            COALESCE(( SELECT sum(o.custo) AS sum
                   FROM manutencao_frota o
                  WHERE o.maquina_id = c.maquina_id AND o.status <> 'cancelled'::text AND fn_frota_os_competencia(o.data_inicio, o.data_fim) > (h.d - 365) AND fn_frota_os_competencia(o.data_inicio, o.data_fim) <= h.d), 0::numeric) AS manutencao,
            COALESCE(( SELECT sum(s.quantidade * COALESCE(s.custo_unitario, 0::numeric)) AS sum
                   FROM movimentacoes_estoque s
                  WHERE s.maquina_id = c.maquina_id AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL AND COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text AND NOT (EXISTS ( SELECT 1
                           FROM movimentacoes_estoque e
                          WHERE e.tenant_id = s.tenant_id AND e.observacao = ('estorno_de:'::text || s.id::text))) AND s.data_movimentacao > (h.d - 365) AND s.data_movimentacao <= h.d), 0::numeric) AS insumos,
            COALESCE(( SELECT sum(COALESCE(cp.valor_original, cp.valor_total)) AS sum
                   FROM contas_pagar cp
                  WHERE cp.maquina_id = c.maquina_id AND upper(COALESCE(cp.status, ''::text)) <> 'CANCELADO'::text AND fn_titulo_competencia(cp.data_emissao, cp.created_at) > (h.d - 365) AND fn_titulo_competencia(cp.data_emissao, cp.created_at) <= h.d), 0::numeric) AS despesas
           FROM vw_frota_custo_maquina c
             CROSS JOIN ( SELECT timezone('America/Sao_Paulo'::text, now())::date AS d) h
        )
 SELECT maquina_id,
    tenant_id,
    fazenda_id,
    maquina_nome,
    maquina_status,
    usa_km,
    round(combustivel, 2) AS combustivel,
    round(manutencao, 2) AS manutencao,
    depreciacao,
    round(insumos, 2) AS insumos_estoque,
    round(despesas, 2) AS despesas_notas,
    round(combustivel + manutencao + insumos + despesas + COALESCE(depreciacao, 0::numeric), 2) AS custo_total,
    uso,
    custo_por_unidade,
    motivo_sem_custo
   FROM x;

create or replace view public.vw_frota_conciliacao_mensal with (security_invoker = true) as
 WITH lim AS (
         SELECT date_trunc('month'::text, timezone('America/Sao_Paulo'::text, now())::date - '11 mons'::interval)::date AS ini
        ), leituras AS (
         SELECT a.maquina_id,
            date_trunc('month'::text, a.data::timestamp with time zone)::date AS mes,
            a.valor_medidor AS v
           FROM abastecimentos a,
            lim
          WHERE a.valor_medidor > 0::numeric AND a.data >= lim.ini AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
        UNION ALL
         SELECT o.maquina_id,
            date_trunc('month'::text, COALESCE((o.data_fim AT TIME ZONE 'America/Sao_Paulo')::date, o.data_inicio)::timestamp with time zone)::date AS date_trunc,
            o.valor_medidor
           FROM manutencao_frota o,
            lim
          WHERE o.valor_medidor > 0::numeric AND o.status <> 'cancelled'::text AND COALESCE((o.data_fim AT TIME ZONE 'America/Sao_Paulo')::date, o.data_inicio) >= lim.ini AND fn_frota_leitura_na_escala_atual(o.maquina_id, COALESCE((o.data_fim AT TIME ZONE 'America/Sao_Paulo')::date, o.data_inicio), o.created_at)
        UNION ALL
         SELECT c.maquina_id,
            date_trunc('month'::text, c.data::timestamp with time zone)::date AS date_trunc,
            c.leitura_medidor
           FROM frota_checklists c,
            lim
          WHERE c.leitura_medidor > 0::numeric AND c.data >= lim.ini AND fn_frota_leitura_na_escala_atual(c.maquina_id, c.data, c.created_at)
        UNION ALL
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS date_trunc,
            p.medidor_inicial
           FROM frota_apontamentos p,
            lim
          WHERE p.medidor_inicial > 0::numeric AND p.data >= lim.ini AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        UNION ALL
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS date_trunc,
            p.medidor_final
           FROM frota_apontamentos p,
            lim
          WHERE p.medidor_final > 0::numeric AND p.data >= lim.ini AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        ), medido AS (
         SELECT leituras.maquina_id,
            leituras.mes,
            max(leituras.v) - min(leituras.v) AS uso_medido
           FROM leituras
          GROUP BY leituras.maquina_id, leituras.mes
        ), apontado AS (
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS mes,
            sum(p.uso) AS uso_apontado,
            COALESCE(sum(p.custo_total), 0::numeric) + COALESCE(sum(p.custo_operador), 0::numeric) AS custo_distribuido,
            COALESCE(sum(p.custo_operador), 0::numeric) AS custo_operador
           FROM frota_apontamentos p,
            lim
          WHERE p.data >= lim.ini
          GROUP BY p.maquina_id, (date_trunc('month'::text, p.data::timestamp with time zone)::date)
        ), comb AS (
         SELECT a.maquina_id,
            date_trunc('month'::text, a.data::timestamp with time zone)::date AS mes,
            sum(a.valor_total) AS custo
           FROM abastecimentos a,
            lim
          WHERE a.data >= lim.ini
          GROUP BY a.maquina_id, (date_trunc('month'::text, a.data::timestamp with time zone)::date)
        ), os AS (
         SELECT o.maquina_id,
            date_trunc('month'::text, fn_frota_os_competencia(o.data_inicio, o.data_fim)::timestamp with time zone)::date AS mes,
            sum(o.custo) AS custo
           FROM manutencao_frota o,
            lim
          WHERE o.status <> 'cancelled'::text AND fn_frota_os_competencia(o.data_inicio, o.data_fim) >= lim.ini
          GROUP BY o.maquina_id, (date_trunc('month'::text, fn_frota_os_competencia(o.data_inicio, o.data_fim)::timestamp with time zone)::date)
        ), ins AS (
         SELECT s.maquina_id,
            date_trunc('month'::text, s.data_movimentacao::timestamp with time zone)::date AS mes,
            sum(s.quantidade * COALESCE(s.custo_unitario, 0::numeric)) AS custo
           FROM movimentacoes_estoque s,
            lim
          WHERE s.maquina_id IS NOT NULL AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL AND s.data_movimentacao >= lim.ini AND COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text AND NOT (EXISTS ( SELECT 1
                   FROM movimentacoes_estoque x
                  WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:'::text || s.id::text)))
          GROUP BY s.maquina_id, (date_trunc('month'::text, s.data_movimentacao::timestamp with time zone)::date)
        ), chaves AS (
         SELECT medido.maquina_id,
            medido.mes
           FROM medido
        UNION
         SELECT apontado.maquina_id,
            apontado.mes
           FROM apontado
        UNION
         SELECT comb.maquina_id,
            comb.mes
           FROM comb
        UNION
         SELECT os.maquina_id,
            os.mes
           FROM os
        UNION
         SELECT ins.maquina_id,
            ins.mes
           FROM ins
        ), calc AS (
         SELECT m.tenant_id,
            m.fazenda_id,
            m.id AS maquina_id,
            m.nome AS maquina_nome,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            k.mes,
            COALESCE(md.uso_medido, 0::numeric) AS uso_medido,
            COALESCE(ap.uso_apontado, 0::numeric) AS uso_apontado,
            COALESCE(cb.custo, 0::numeric) AS custo_combustivel,
            COALESCE(os.custo, 0::numeric) AS custo_manutencao,
            COALESCE(ins.custo, 0::numeric) AS custo_insumos,
            COALESCE(md.uso_medido, 0::numeric) * fn_frota_depreciacao_unidade(m.id) AS custo_depreciacao,
            COALESCE(ap.custo_distribuido, 0::numeric) AS custo_distribuido,
            COALESCE(ap.custo_operador, 0::numeric) AS custo_operador
           FROM chaves k
             JOIN maquinas m ON m.id = k.maquina_id
             LEFT JOIN medido md ON md.maquina_id = k.maquina_id AND md.mes = k.mes
             LEFT JOIN apontado ap ON ap.maquina_id = k.maquina_id AND ap.mes = k.mes
             LEFT JOIN comb cb ON cb.maquina_id = k.maquina_id AND cb.mes = k.mes
             LEFT JOIN os ON os.maquina_id = k.maquina_id AND os.mes = k.mes
             LEFT JOIN ins ON ins.maquina_id = k.maquina_id AND ins.mes = k.mes
        )
 SELECT tenant_id,
    fazenda_id,
    maquina_id,
    maquina_nome,
    usa_km,
    mes,
    round(uso_medido, 1) AS uso_medido,
    round(uso_apontado, 1) AS uso_apontado,
    round(uso_medido - uso_apontado, 1) AS nao_apontado,
        CASE
            WHEN uso_medido > 0::numeric THEN round(100::numeric * (uso_medido - uso_apontado) / uso_medido, 1)
            ELSE NULL::numeric
        END AS nao_apontado_pct,
    round(custo_combustivel, 2) AS custo_combustivel,
    round(custo_manutencao, 2) AS custo_manutencao,
    round(custo_depreciacao, 2) AS custo_depreciacao,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao + custo_operador, 2) AS custo_real,
    round(custo_distribuido, 2) AS custo_distribuido,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao + custo_operador - custo_distribuido, 2) AS diferenca,
    uso_medido > 0::numeric AND (uso_medido - uso_apontado) > (0.10 * uso_medido) AS sem_dono,
    round(custo_insumos, 2) AS custo_insumos
   FROM calc;

CREATE OR REPLACE FUNCTION public.frota_indicadores(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_de date; v_ate date; v_dias int;
    v_total int; v_baixadas int; v_uteis int; v_paradas int;
    v_comb numeric; v_oficina numeric; v_corretivas int; v_horas_paradas numeric;
    v_horas_trab numeric; v_mttr numeric; v_disp numeric; v_mtbf numeric;
    v_ini_ts timestamptz; v_fim_ts timestamptz; v_teto_ts timestamptz;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('frota')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores da frota.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;

    v_ate := LEAST(COALESCE(p_ate, v_hoje), v_hoje);
    v_de  := COALESCE(p_de, date_trunc('month', v_ate)::date);
    IF v_de > v_ate THEN
        RAISE EXCEPTION 'O início do período é depois do fim.' USING ERRCODE = 'P0001';
    END IF;
    v_dias := v_ate - v_de + 1;
    v_ini_ts := v_de::timestamp AT TIME ZONE 'America/Sao_Paulo';
    v_fim_ts := (v_ate + 1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
    v_teto_ts := LEAST(v_fim_ts, now());   -- o que ainda nao passou nao conta nem como parada nem como disponivel

    SELECT count(*), count(*) FILTER (WHERE status = 'inactive'), count(*) FILTER (WHERE status <> 'inactive'),
           count(*) FILTER (WHERE status IN ('maintenance', 'broken', 'reforming'))
      INTO v_total, v_baixadas, v_uteis, v_paradas
      FROM maquinas WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(sum(valor_total), 0) INTO v_comb FROM abastecimentos
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND data BETWEEN v_de AND v_ate;

    SELECT COALESCE(sum(custo), 0) INTO v_oficina FROM manutencao_frota
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status <> 'cancelled'
       AND public.fn_frota_os_competencia(data_inicio, data_fim) BETWEEN v_de AND v_ate;

    SELECT count(*) INTO v_corretivas FROM manutencao_frota o JOIN maquinas m ON m.id = o.maquina_id
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status <> 'cancelled' AND o.data_inicio::date BETWEEN v_de AND v_ate
       AND NOT fn_maquina_usa_km(m.tipo_medidor);

    -- FRO-07: horas paradas = intervalo de parada da OS (corretiva ou preventiva); parada sem fim vai ate a conclusao ou agora.
    -- Sem horario, so a OS que esta na oficina/aguardando peca conta, desde o inicio. OS aberta com a maquina trabalhando nao conta.
    -- Os intervalos da mesma maquina sao unidos: duas OS ao mesmo tempo sao uma parada so.
    SELECT COALESCE(sum(extract(epoch FROM (upper(r) - lower(r))) / 3600.0), 0) INTO v_horas_paradas
      FROM (SELECT unnest(range_agg(tstzrange(GREATEST(p.ini, v_ini_ts), LEAST(p.fim, v_teto_ts)))) AS r
              FROM (SELECT o.maquina_id,
                           COALESCE(o.parada_inicio, o.data_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo') AS ini,
                           COALESCE(o.parada_fim, CASE WHEN o.status = 'completed' THEN o.data_fim END, now()) AS fim
                      FROM manutencao_frota o JOIN maquinas m ON m.id = o.maquina_id AND m.status <> 'inactive'
                     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
                       AND o.status <> 'cancelled'
                       AND (o.parada_inicio IS NOT NULL OR o.status IN ('in_progress', 'waiting_parts'))) p
             WHERE p.ini < v_teto_ts AND p.fim > v_ini_ts AND p.fim > p.ini
             GROUP BY p.maquina_id) u;

    -- tempo de reparo: so das corretivas em que a maquina parou
    SELECT avg(extract(epoch FROM (o.parada_fim - o.parada_inicio)) / 3600.0) INTO v_mttr
      FROM manutencao_frota o
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status = 'completed' AND (o.data_fim AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN v_de AND v_ate
       AND o.parada_fim > o.parada_inicio;

    -- horas trabalhadas: por maquina de horimetro, maior - menor leitura do periodo (so da escala atual do medidor)
    SELECT COALESCE(sum(x.h), 0) INTO v_horas_trab FROM (
        SELECT l.maquina_id, max(l.v) - min(l.v) AS h FROM (
            SELECT a.maquina_id, a.valor_medidor AS v FROM abastecimentos a WHERE a.tenant_id = p_tenant_id AND a.valor_medidor > 0
               AND a.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
            UNION ALL
            SELECT c.maquina_id, c.leitura_medidor FROM frota_checklists c WHERE c.tenant_id = p_tenant_id AND c.leitura_medidor > 0
               AND c.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(c.maquina_id, c.data, c.created_at)
            UNION ALL
            SELECT p.maquina_id, p.medidor_final FROM frota_apontamentos p WHERE p.tenant_id = p_tenant_id AND p.medidor_final > 0
               AND p.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        ) l JOIN maquinas m ON m.id = l.maquina_id AND NOT fn_maquina_usa_km(m.tipo_medidor)
          AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
        GROUP BY l.maquina_id) x;

    v_disp := CASE WHEN v_uteis > 0 THEN GREATEST(0, 100.0 * (1 - v_horas_paradas / (v_uteis * extract(epoch FROM (v_teto_ts - v_ini_ts)) / 3600.0))) END;
    v_mtbf := CASE WHEN v_corretivas > 0 THEN v_horas_trab / v_corretivas END;

    RETURN jsonb_build_object(
        'de', v_de, 'ate', v_ate, 'dias', v_dias,
        'total_maquinas', v_total, 'baixadas', v_baixadas, 'paradas_agora', v_paradas,
        'combustivel_periodo', round(v_comb, 2), 'oficina_periodo', round(v_oficina, 2),
        'corretivas_periodo', v_corretivas, 'horas_paradas', round(v_horas_paradas, 1),
        'horas_trabalhadas', round(v_horas_trab, 1),
        'disponibilidade_pct', round(v_disp, 1), 'mtbf_horas', round(v_mtbf, 0), 'mttr_horas', round(v_mttr, 1));
END;
$function$;

create or replace view public.vw_frota_bomba_fechamento with (security_invoker = true) as
 WITH base AS (
         SELECT f.id,
            f.tenant_id,
            f.fazenda_id,
            f.deposito_id,
            f.data_inicio,
            f.data_fim,
            f.leitura_inicial,
            f.leitura_final,
            f.observacao,
            f.created_at,
            f.created_by,
            d.nome AS deposito_nome,
            (f.leitura_final - f.leitura_inicial) AS litros_bomba,
            s.litros_abastecimento, s.litros_transferencia, s.litros_requisicao,
            (s.litros_abastecimento + s.litros_transferencia + s.litros_requisicao) AS litros_estoque,
            f.produto_id,
            p.nome AS produto_nome,
            f.saldo_fisico,
            CASE
                WHEN f.ajuste_movimentacao_id IS NULL AND f.saldo_fisico IS NOT NULL AND f.produto_id IS NOT NULL
                THEN COALESCE(public.frota_bomba_saldo_atual(f.id), f.saldo_sistema)
                ELSE f.saldo_sistema
            END AS saldo_sistema,
            f.tolerancia_pct,
            f.ajuste_movimentacao_id,
            f.ocorrencia_em
           FROM ((frota_bomba_fechamentos f
             JOIN depositos d ON ((d.id = f.deposito_id)))
             LEFT JOIN produtos p ON ((p.id = f.produto_id)))
             CROSS JOIN LATERAL (
               -- tudo o que saiu do tanque no período; acerto de saldo (régua ou inventário) não passou pela bomba
               SELECT COALESCE(sum(m.quantidade) FILTER (WHERE m.observacao ~~ 'abastecimento_id:%'), 0::numeric) AS litros_abastecimento,
                      COALESCE(sum(m.quantidade) FILTER (WHERE m.observacao ~~ 'transfer_id:%'), 0::numeric) AS litros_transferencia,
                      COALESCE(sum(m.quantidade) FILTER (WHERE COALESCE(m.observacao, '') !~~ 'abastecimento_id:%' AND COALESCE(m.observacao, '') !~~ 'transfer_id:%'), 0::numeric) AS litros_requisicao
                 FROM movimentacoes_estoque m
                WHERE m.tenant_id = f.tenant_id AND m.deposito_id = f.deposito_id AND m.tipo = ANY (ARRAY['SAIDA'::text, 'out'::text]) AND m.deleted_at IS NULL
                  AND m.data_movimentacao >= f.data_inicio AND m.data_movimentacao <= f.data_fim
                  AND COALESCE(m.observacao, '') !~* '^(ajuste_bomba:|estorno_de:|ajuste (autom|de invent))'
                  AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.tenant_id = m.tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
                  -- fechamento sem o combustível informado: só produto que esse tanque já abasteceu (o depósito pode guardar peças)
                  AND (m.produto_id = f.produto_id OR (f.produto_id IS NULL AND m.produto_id IN (SELECT x.produto_id FROM movimentacoes_estoque x
                        WHERE x.tenant_id = f.tenant_id AND x.deposito_id = f.deposito_id AND x.observacao ~~ 'abastecimento_id:%')))
             ) s
        )
 SELECT id,
    tenant_id,
    fazenda_id,
    deposito_id,
    data_inicio,
    data_fim,
    leitura_inicial,
    leitura_final,
    observacao,
    created_at,
    created_by,
    deposito_nome,
    litros_bomba,
    litros_estoque,
    round((litros_bomba - litros_estoque), 2) AS diferenca,
        CASE
            WHEN (litros_bomba > (0)::numeric) THEN round((((100)::numeric * (litros_bomba - litros_estoque)) / litros_bomba), 1)
            ELSE NULL::numeric
        END AS diferenca_pct,
        CASE
            WHEN (abs((litros_bomba - litros_estoque)) <= ((tolerancia_pct / 100.0) * GREATEST(litros_bomba, litros_estoque))) THEN 'OK'::text
            WHEN (litros_bomba > litros_estoque) THEN 'SAIDA_SEM_LANCAMENTO'::text
            ELSE 'LANCADO_A_MAIS'::text
        END AS situacao,
    produto_id,
    produto_nome,
    saldo_fisico,
    saldo_sistema,
    tolerancia_pct,
    ajuste_movimentacao_id,
    ocorrencia_em,
        CASE
            WHEN ((saldo_fisico IS NOT NULL) AND (saldo_sistema IS NOT NULL)) THEN round((saldo_fisico - saldo_sistema), 2)
            ELSE NULL::numeric
        END AS diferenca_fisica,
        CASE
            WHEN ((saldo_fisico IS NOT NULL) AND (saldo_sistema IS NOT NULL) AND (GREATEST(saldo_fisico, saldo_sistema) > (0)::numeric)) THEN round((((100)::numeric * (saldo_fisico - saldo_sistema)) / GREATEST(saldo_fisico, saldo_sistema)), 1)
            ELSE NULL::numeric
        END AS diferenca_fisica_pct,
        CASE
            WHEN ((saldo_fisico IS NULL) OR (saldo_sistema IS NULL)) THEN NULL::text
            WHEN (abs((saldo_fisico - saldo_sistema)) <= ((tolerancia_pct / 100.0) * GREATEST(saldo_fisico, saldo_sistema))) THEN 'OK'::text
            WHEN (saldo_fisico < saldo_sistema) THEN 'FALTA'::text
            ELSE 'SOBRA'::text
        END AS situacao_fisica,
    litros_abastecimento,
    litros_transferencia,
    litros_requisicao
   FROM base b;
