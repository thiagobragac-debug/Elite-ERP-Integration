-- Lote 10 (FRO-09 e FRO-10): depreciação que não salta na troca do medidor nem some com a máquina parada; limite do plano na reativação.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.financeiro_dre_economico(date,date,uuid,text)', 'ac3381e5f2b5eccb5d06e7f05453d664'),
    ('public.frota_baixar_maquina(uuid,date,text,numeric,uuid,date)', '84575f828f7c9df797d154d59054d3ad'),
    ('public.enforce_tenant_maquina_limit()', 'cc76243bc78517ccaf851b368307b1a9')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- Vida útil em anos por tipo. O valor 5 gravado em todas as máquinas era só o padrão da coluna: nenhuma tela permitia informar.
create or replace function public.fn_frota_vida_anos_padrao(p_tipo text, p_tipo_medidor text)
 returns numeric language sql immutable set search_path to 'public'
as $function$
  select case when lower(coalesce(p_tipo, '')) ~ 'moto(\M|cicleta)' then 5
              when lower(coalesce(p_tipo, '')) ~ '(picape|pick-up|pickup|utilit|carro|camioneta)' then 7
              else 10 end::numeric;
$function$;
revoke all on function public.fn_frota_vida_anos_padrao(text, text) from public, anon;
grant execute on function public.fn_frota_vida_anos_padrao(text, text) to authenticated, service_role;
alter table public.maquinas alter column vida_util_anos drop default;
update public.maquinas set vida_util_anos = null where vida_util_anos = 5;
alter table public.maquinas drop constraint if exists maquinas_vida_util_anos_chk;
alter table public.maquinas add constraint maquinas_vida_util_anos_chk check (vida_util_anos is null or vida_util_anos between 1 and 50) not valid;
comment on column public.maquinas.vida_util_anos is 'Vida útil em anos para a depreciação por tempo; vazio = padrão do tipo (fn_frota_vida_anos_padrao).';

-- Depreciação de cada máquina da fazenda, mês a mês, desde a compra: a maior entre "pelo uso" e "pelo tempo", sem passar do valor
-- de compra menos o valor de revenda. O uso é medido numa contagem contínua: a troca do medidor soma o que o antigo marcava.
create or replace function public.fn_frota_depreciacao_mensal(p_tenant uuid, p_ate date, p_maquina uuid default null)
 returns table(maquina_id uuid, fazenda_id uuid, mes date, ini date, fim date, valor numeric, pelo_uso numeric, pelo_tempo numeric)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  with m as materialized (
    select q.id, q.fazenda_id, q.data_aquisicao, (q.created_at at time zone 'America/Sao_Paulo')::date as cadastro,
           coalesce(q.vida_util_uso, d.vida_util_uso) as vida, coalesce(q.medidor_aquisicao, 0) as aquisicao,
           q.valor_compra * (1 - coalesce(q.valor_residual_pct, d.valor_residual_pct, 0) / 100.0) as base,
           coalesce(q.vida_util_anos, public.fn_frota_vida_anos_padrao(q.tipo, q.tipo_medidor)) as anos,
           -- vai até o fim do mês pedido; a parte do período é acertada por quem chama
           least((date_trunc('month', p_ate) + interval '1 month - 1 day')::date, (now() at time zone 'America/Sao_Paulo')::date, q.data_baixa) as d1
      from public.maquinas q
     cross join lateral public.fn_frota_depreciacao_padrao(q.tipo, q.tipo_medidor) d
     where q.tenant_id = p_tenant and (p_maquina is null or q.id = p_maquina)
       and q.valor_compra > 0 and coalesce(q.propriedade, 'Próprio') = 'Próprio'
  ), leit as materialized (
    select l.maquina_id, l.data,
           least(greatest(l.valor_medidor + coalesce((select sum(j.leitura_anterior - j.leitura_nova) from public.frota_medidor_ajustes j
                    where j.maquina_id = l.maquina_id and (j.data < l.data or (j.data = l.data and j.created_at <= l.created_at))), 0)
                 - m.aquisicao, 0), m.vida) as usado
      from public.vw_frota_leituras l join m on m.id = l.maquina_id
     where l.data <= m.d1 and (m.data_aquisicao is null or l.data >= m.data_aquisicao)
  ), x as (
    -- sem data de compra, conta desde o cadastro (ou desde o primeiro lançamento, se for anterior)
    select m.*, coalesce(m.data_aquisicao, least(m.cadastro, (select min(l.data) from leit l where l.maquina_id = m.id))) as d0 from m
  ), mes_uso as (
    select l.maquina_id, date_trunc('month', l.data)::date as mes, min(l.usado) as menor, max(l.usado) as maior from leit l group by 1, 2
  ), grade as (
    select x.*, g::date as mes, greatest(g::date, x.d0) as ini, least((g + interval '1 month - 1 day')::date, x.d1) as fim,
           extract(day from (g + interval '1 month - 1 day'))::numeric as dias_mes, u.menor, u.maior
      from x cross join lateral generate_series(date_trunc('month', x.d0::timestamp), date_trunc('month', x.d1::timestamp), interval '1 month') g
      left join mes_uso u on u.maquina_id = x.id and u.mes = g::date
     where x.d0 <= x.d1
  ), conta as (
    select r.*,
           -- com leitura no mês anterior, o uso conta desde ela (senão a máquina com uma leitura por mês não teria uso nenhum)
           coalesce(r.maior - least(coalesce(lag(r.maior) over w, r.menor), r.menor), 0) * r.base / r.vida as uso_rs,
           case when coalesce(max(r.maior) over (w rows unbounded preceding), 0) >= r.vida then 0
                else r.base / (r.anos * 12) * (r.fim - r.ini + 1) / r.dias_mes end as tempo_rs
      from grade r window w as (partition by r.id order by r.mes)
  ), soma as (
    select c.*, greatest(c.uso_rs, c.tempo_rs) as bruto, sum(greatest(c.uso_rs, c.tempo_rs)) over (partition by c.id order by c.mes) as acumulado from conta c
  )
  select s.id, s.fazenda_id, s.mes, s.ini, s.fim, least(s.acumulado, s.base) - least(s.acumulado - s.bruto, s.base), s.uso_rs, s.tempo_rs from soma s;
$function$;
revoke all on function public.fn_frota_depreciacao_mensal(uuid, date, uuid) from public, anon, authenticated;
grant execute on function public.fn_frota_depreciacao_mensal(uuid, date, uuid) to service_role;

CREATE OR REPLACE FUNCTION public.financeiro_dre_economico(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;

    -- depreciação: só sem filtro de centro de custo
    IF v_cc IS NULL THEN
        RETURN QUERY
        SELECT 'DEPRECIACAO'::text, 'Depreciação de máquinas (pelo uso ou pelo tempo, o que for maior)'::text, d.mes,
               -- período que corta o mês leva só a parte dos dias
               round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2),
               count(DISTINCT d.maquina_id)
          FROM public.fn_frota_depreciacao_mensal(v_t, p_fim) d
         WHERE d.valor > 0 AND d.fim >= p_inicio AND d.ini <= p_fim
           AND (p_fazenda IS NULL OR d.fazenda_id = p_fazenda)
         GROUP BY d.mes
        HAVING round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2) <> 0;
    END IF;

    -- variação do valor do rebanho (bovinocultura)
    IF v_cc IS NULL OR v_cc = 'bovinocultura' THEN
        RETURN QUERY
        WITH meses AS (
            SELECT gs::date AS m_ini,
                   LEAST((gs + interval '1 month - 1 day')::date, p_fim) AS m_fim,
                   GREATEST(gs::date, p_inicio) - 1 AS ref
              FROM generate_series(date_trunc('month', p_inicio::timestamp), date_trunc('month', p_fim::timestamp), interval '1 month') gs
        ), preco AS (
            SELECT mo.m_ini, mo.m_fim, mo.ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS p_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS p_ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS bz_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS bz_ref
              FROM meses mo
        ), base AS (
            SELECT pr.m_ini, a.id AS animal_id,
                   -- rendimento de carcaça configurável por fazenda (parâmetro rendimentoCarcaca; padrão 52%); @ = 15 kg de carcaça
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, a.fazenda_id) / 100.0 / 15.0 AS k, a.peso_inicial, a.valor_compra, COALESCE(a.data_entrada, a.created_at::date) AS entrada,
                   pr.m_fim, pr.ref, pr.p_fim, pr.p_ref, pr.bz_fim, pr.bz_ref,
                   -- categoria (mesma regra de utils/valorRebanho): vaca gorda com 12% de deságio; bezerro por cabeça
                   CASE WHEN lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' THEN 0.88 ELSE 1 END AS f_cat,
                   lower(COALESCE(a.categoria, '')) ~ '^bezerr' AS bezerro
              FROM preco pr
              JOIN public.animais a ON a.tenant_id = v_t AND a.deleted_at IS NULL AND a.status <> 'EXCLUIDO'
               AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
               AND COALESCE(a.data_entrada, a.created_at::date) <= pr.m_fim
               AND (a.baixa_data > pr.m_fim OR (a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')))
             WHERE pr.p_fim IS NOT NULL
               -- CPC 29: matrizes e touros também são ativo biológico e variam o resultado
        ), val AS (
            SELECT b.m_ini, b.animal_id,
                   CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_fim
                        ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.m_fim ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_fim * b.f_cat
                   END AS v_fim,
                   CASE WHEN b.entrada <= b.ref THEN
                            CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_ref
                                 ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.ref ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_ref * b.f_cat END
                        ELSE
                            COALESCE(NULLIF(b.valor_compra, 0),
                                     CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                          ELSE NULLIF(b.peso_inicial, 0) * b.k * b.f_cat *
                                               (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                     END)
                   END AS v_ref
              FROM base b
        )
        SELECT 'VAR_REBANHO'::text, 'Variação do valor do rebanho (a mercado, não realizada)'::text, v.m_ini,
               round(sum(v.v_fim - v.v_ref), 2), count(*)
          FROM val v
         WHERE v.v_fim IS NOT NULL AND v.v_ref IS NOT NULL
         GROUP BY v.m_ini
        HAVING round(sum(v.v_fim - v.v_ref), 2) <> 0;
    END IF;
END $function$;

-- Valor contábil na baixa: a depreciação por hora vira zero quando a máquina passa da vida útil, e a conta antiga devolvia o valor
-- cheio de compra (trator de R$ 300 mil com 12.000 h saía por R$ 300 mil). Agora usa o maior entre o uso total e a soma mensal do DRE.
CREATE OR REPLACE FUNCTION public.frota_baixar_maquina(p_id uuid, p_data date, p_motivo text, p_valor numeric DEFAULT NULL::numeric, p_comprador_id uuid DEFAULT NULL::uuid, p_vencimento date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_m public.maquinas%ROWTYPE;
    v_uso numeric; v_dep numeric; v_res numeric; v_contabil numeric; v_tit uuid; v_cat uuid;
BEGIN
    SELECT * INTO v_m FROM public.maquinas WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Máquina não encontrada.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_m.fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode dar baixa em máquinas.' USING ERRCODE = '42501';
    END IF;
    IF v_m.data_baixa IS NOT NULL THEN RAISE EXCEPTION 'Esta máquina já teve baixa em %.', to_char(v_m.data_baixa, 'DD/MM/YYYY'); END IF;
    IF p_motivo IS NULL OR p_motivo NOT IN ('VENDA', 'SUCATA', 'PERDA_TOTAL', 'DEVOLUCAO', 'DOACAO') THEN
        RAISE EXCEPTION 'Informe o motivo da baixa.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN RAISE EXCEPTION 'A data da baixa é obrigatória e não pode ser futura.'; END IF;
    IF coalesce(p_valor, 0) < 0 THEN RAISE EXCEPTION 'O valor não pode ser negativo.'; END IF;
    IF p_motivo = 'VENDA' AND coalesce(p_valor, 0) <= 0 THEN RAISE EXCEPTION 'Informe o valor da venda.'; END IF;
    IF EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.maquina_id = p_id AND lower(coalesce(o.status, '')) NOT IN ('completed', 'cancelled')) THEN
        RAISE EXCEPTION 'Há ordem de serviço aberta para esta máquina: conclua ou cancele antes da baixa.';
    END IF;

    -- valor contábil = compra - depreciação (uso ou tempo, a maior), sem passar do valor residual
    v_uso := greatest(coalesce(CASE WHEN public.fn_maquina_usa_km(v_m.tipo_medidor) THEN v_m.quilometragem_atual ELSE v_m.horimetro_atual END, 0)
             + coalesce(v_m.medidor_deslocamento, 0) - coalesce(v_m.medidor_aquisicao, 0), 0);
    SELECT coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0),
           v_m.valor_compra * (1 - coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0) / 100.0)
             * least(v_uso / nullif(coalesce(v_m.vida_util_uso, d.vida_util_uso), 0), 1)
      INTO v_res, v_dep FROM public.fn_frota_depreciacao_padrao(v_m.tipo, v_m.tipo_medidor) d;
    IF v_m.valor_compra IS NOT NULL THEN
        v_dep := greatest(coalesce(v_dep, 0), coalesce((SELECT sum(x.valor * greatest(least(x.fim, p_data) - x.ini + 1, 0) / (x.fim - x.ini + 1))
                                                           FROM public.fn_frota_depreciacao_mensal(v_tenant, p_data, p_id) x), 0));
        v_contabil := round(greatest(v_m.valor_compra - v_dep, v_m.valor_compra * coalesce(v_res, 0) / 100), 2);
    END IF;

    IF p_motivo = 'VENDA' THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: a venda gera um título a receber e seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
        END IF;
        SELECT c.id INTO v_cat FROM public.categorias_sistema c
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(c.nome) = 'venda de imobilizado' LIMIT 1;
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id, origem_modulo)
        VALUES (v_tenant, v_m.fazenda_id, p_comprador_id, 'Venda de imobilizado - ' || v_m.nome, round(p_valor, 2),
                coalesce(p_vencimento, p_data), 'PENDENTE', v_cat, 'venda_maquina')
        RETURNING id INTO v_tit;
    END IF;

    UPDATE public.maquinas
       SET status = 'inactive', data_baixa = p_data, motivo_baixa = p_motivo, valor_baixa = p_valor,
           valor_contabil_baixa = v_contabil, baixa_conta_receber_id = v_tit
     WHERE id = p_id AND tenant_id = v_tenant;

    RETURN jsonb_build_object('valor_contabil', v_contabil,
        'resultado', CASE WHEN p_motivo = 'VENDA' AND v_contabil IS NOT NULL THEN round(p_valor - v_contabil, 2) END,
        'conta_receber_id', v_tit);
END $function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_maquina_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL OR COALESCE(NEW.status, '') = 'inactive' THEN RETURN NEW; END IF;
    -- na edição, só a passagem de inativa para ativa ocupa uma vaga do plano
    IF TG_OP = 'UPDATE' AND COALESCE(OLD.status, '') <> 'inactive' THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT maquinas_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF COALESCE(v_limit, 0) > 0 THEN
        -- duas pessoas cadastrando ou reativando ao mesmo tempo não passam juntas
        PERFORM pg_advisory_xact_lock(hashtext('limite_maquinas'), hashtext(NEW.tenant_id::text));
        SELECT count(*) INTO v_count FROM maquinas WHERE tenant_id = NEW.tenant_id AND status IS DISTINCT FROM 'inactive' AND id IS DISTINCT FROM NEW.id;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Seu plano % permite até % máquina(s) ativa(s). Dê baixa em uma máquina parada ou mude de plano para %.', v_plano, v_limit,
                CASE WHEN TG_OP = 'UPDATE' THEN 'reativar esta' ELSE 'cadastrar mais' END
                USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;
drop trigger if exists trg_enforce_maquina_limit on public.maquinas;
create trigger trg_enforce_maquina_limit before insert or update of status on public.maquinas
  for each row execute function public.enforce_tenant_maquina_limit();
