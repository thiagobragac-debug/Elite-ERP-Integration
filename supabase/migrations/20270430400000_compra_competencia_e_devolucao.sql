-- Lote 8 (CMP-01, CMP-02, CMP-03, FIN-09): compra e devolução na data em que acontecem.
--   CMP-01: nota emitida em mês já fechado e recebida agora entra com a data da ENTRADA; devolução de nota de mês
--           fechado vira crédito de hoje, já descontado da parcela, sem reescrever o mês fechado.
--   CMP-02: devolução ao fornecedor deixa de contar como consumo (DRE, cobertura, giro) e reduz a compra.
--   CMP-03: devolução reduz também as guias de imposto retido; do fornecedor sai só o líquido.
--   FIN-09: conta recorrente que cai em mês fechado é lançada na data de hoje (vencimento original) e as próximas seguem.
-- Usa fn_periodo_contabil_aberto, criada em 20270430300000.

-- Quanto da nota virou estoque, já sem o que foi devolvido e abatido das parcelas.
-- O mês da data já estava fechado naquele momento? (mesma escolha de período de fn_periodo_contabil_exigir)
create or replace function public.fn_mes_ja_fechado_em(p_tenant uuid, p_fazenda uuid, p_data date, p_momento timestamptz)
returns boolean language sql stable security definer set search_path to 'public' as $function$
    select coalesce((
        select (p.status = 'FECHADO' and coalesce(p.fechado_em, '-infinity') <= p_momento)
               or (p.data_bloqueio_automatico is not null and (p_momento at time zone 'America/Sao_Paulo')::date >= p.data_bloqueio_automatico)
          from public.periodos_contabeis p
         where p.tenant_id = p_tenant and (p.fazenda_id is null or p.fazenda_id = p_fazenda)
           and p.ano = extract(year from p_data)::int and p.mes = extract(month from p_data)::int
         order by p.fazenda_id nulls last
         limit 1), false);
$function$;
revoke all on function public.fn_mes_ja_fechado_em(uuid, uuid, date, timestamptz) from public, anon, authenticated;

create or replace function public.fn_nota_entrada_fracao_estoque(p_nota uuid)
returns numeric language sql stable security definer set search_path to 'public' as $function$
    with i as (
        select coalesce(sum(valor_total), 0) as total, coalesce(sum(valor_total) filter (where is_storable), 0) as estoque
          from public.notas_entrada_itens where nota_id = p_nota
    ), d as (
        select coalesce(sum(x.v), 0) as total, coalesce(sum(x.v) filter (where x.est), 0) as estoque
          from (select (e ->> 'quantidade')::numeric * n.valor_total / nullif(n.quantidade_estoque, 0)
                         * case when c.valor > 0 then c.valor_abatido / c.valor else 0 end as v, n.is_storable as est
                  from public.compras_devolucoes c
                 cross join lateral jsonb_array_elements(case when jsonb_typeof(c.itens) = 'array' then c.itens else '[]'::jsonb end) e
                  join public.notas_entrada_itens n on n.id = (e ->> 'item_id')::uuid
                 where c.nota_id = p_nota) x
    )
    select coalesce(greatest(least(case when i.total - d.total > 0.005 then (i.estoque - d.estoque) / (i.total - d.total)
                                        when i.total > 0 then i.estoque / i.total end, 1), 0), 0)
      from i, d;
$function$;
revoke all on function public.fn_nota_entrada_fracao_estoque(uuid) from public, anon, authenticated;

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_nota_entrada_gerar_titulo(uuid,uuid,uuid,uuid,text,numeric,date,text,text,text)'::regprocedure)) <> '73e3986c3b2b74a19d8ba3704ad80e5d' then
    raise exception 'fn_nota_entrada_gerar_titulo mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_compras_abater(uuid,uuid,numeric,text)'::regprocedure)) <> '01e23447b34fa65245afbabd52447340' then
    raise exception 'fn_compras_abater mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_recorrencias_gerar(uuid,uuid[],uuid)'::regprocedure)) <> 'f0812b228317377d901337f6bb3ba921' then
    raise exception 'fn_recorrencias_gerar mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.financeiro_dre(date,date,uuid,text,text)'::regprocedure)) <> 'cea0354e35bf224647a78766a1bdab49' then
    raise exception 'financeiro_dre mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.get_stock_coverage(uuid,uuid,uuid)'::regprocedure)) <> 'a195d0d1b5d338bff27ea8f529da5a91' then
    raise exception 'get_stock_coverage mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.get_inventory_dashboard_stats(uuid,uuid,uuid)'::regprocedure)) <> '04985e0385c93d4718e08c79e983fdb9' then
    raise exception 'get_inventory_dashboard_stats mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- CMP-01: mês da emissão fechado, vale a data da entrada
CREATE OR REPLACE FUNCTION public.fn_nota_entrada_gerar_titulo(p_tenant_id uuid, p_nota_id uuid, p_fazenda_id uuid, p_fornecedor_id uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_centro_custo text, p_tipo_retencao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_doc text;
  v_num integer := 1;
  v_competencia date;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;
  select numero_nota, serie, data_emissao, data_entrada into v_nota
    from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'Nota de entrada não encontrada nesta empresa.';
  end if;
  v_doc := nullif(btrim(coalesce(v_nota.numero_nota, '')), '');
  if v_doc is not null and nullif(btrim(coalesce(v_nota.serie, '')), '') is not null then
    v_doc := v_doc || '/' || btrim(v_nota.serie);
  end if;

  v_competencia := coalesce(v_nota.data_emissao, v_nota.data_entrada);
  if v_nota.data_entrada is not null and v_competencia < v_nota.data_entrada
     and not public.fn_periodo_contabil_aberto(p_tenant_id, p_fazenda_id, v_competencia) then
    v_competencia := v_nota.data_entrada;
  end if;

  -- Parcelas do fornecedor numeram em sequência (1 de n); cada retenção é um título único (1 de 1).
  if p_tipo_retencao is null then
    select count(*) + 1 into v_num from contas_pagar
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;

  insert into contas_pagar (
    tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
    status, metodo_pagamento, nota_entrada_id, centro_custo, tipo_retencao,
    data_emissao, documento, parcela_num, parcela_total, grupo_parcelas, categoria_id
  ) values (
    p_tenant_id, p_fazenda_id, p_fornecedor_id, p_descricao, p_valor, p_vencimento,
    'PENDENTE', p_metodo, p_nota_id, p_centro_custo, p_tipo_retencao,
    v_competencia, v_doc, v_num,
    case when p_tipo_retencao is null then v_num else 1 end,
    case when p_tipo_retencao is null then p_nota_id end,
    public.fn_nota_entrada_categoria(p_tenant_id, p_nota_id, p_tipo_retencao)
  );

  -- O total de parcelas só se conhece ao lançar a última: atualiza as irmãs.
  if p_tipo_retencao is null then
    update contas_pagar set parcela_total = v_num
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;
end;
$function$;

-- CMP-01 e CMP-03
CREATE OR REPLACE FUNCTION public.fn_compras_abater(p_tenant uuid, p_nota uuid, p_valor numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_nota record;
    r record;
    v_total numeric := round(p_valor, 2);
    v_base numeric;             -- valor das mercadorias da nota (o que dá para devolver)
    v_ret_nota numeric := 0;    -- retenções da nota inteira
    v_ret_soma numeric := 0;    -- soma das guias que ainda existem
    v_ret_alvo numeric := 0;    -- parte da devolução que é imposto retido, não dinheiro do fornecedor
    v_ret_falta numeric := 0;
    v_parte numeric;
    v_ret_abatida numeric := 0;
    v_ret_guia numeric := 0;    -- guia já paga ou de mês fechado: não se mexe, só se avisa
    v_resto numeric;
    v_abatido numeric := 0;
    v_pago numeric;
    v_credito numeric := 0;
    v_compensar numeric := 0;
    v_comp jsonb := '[]'::jsonb;
    v_adiant uuid;
    v_parc uuid;
    v_e jsonb;
BEGIN
    SELECT fornecedor_id, fazenda_id, numero_nota,
           coalesce(iss_retido, 0) + coalesce(irrf_retido, 0) + coalesce(csll_retido, 0) + coalesce(pis_retido, 0)
             + coalesce(cofins_retido, 0) + coalesce(inss_retido, 0) + coalesce(funrural_retido, 0) AS retido
      INTO v_nota FROM notas_entrada WHERE id = p_nota AND tenant_id = p_tenant;

    -- CMP-03: a devolução leva junto a parte do imposto retido que nasceu dessa mercadoria. O fornecedor só tinha a
    -- receber o líquido, então só o líquido sai das parcelas dele.
    v_ret_nota := coalesce(v_nota.retido, 0);
    IF v_ret_nota > 0 THEN
        SELECT round(coalesce(sum(i.valor_total), 0) * public.fn_nota_fator_desconto(p_tenant, p_nota), 2) INTO v_base
          FROM notas_entrada_itens i WHERE i.nota_id = p_nota AND i.tenant_id = p_tenant;
        SELECT coalesce(sum(coalesce(c.valor_original, c.valor_total)), 0) INTO v_ret_soma FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NOT NULL
           AND upper(coalesce(c.status, '')) <> 'CANCELADO';
        IF v_base > 0 AND v_ret_soma > 0 THEN
            v_ret_alvo := least(round(v_total * least(v_ret_nota / v_base, 1), 2), v_ret_soma);
            v_ret_falta := v_ret_alvo;
            FOR r IN
                SELECT c.id, coalesce(c.valor_original, c.valor_total) AS valor, upper(coalesce(c.status, '')) AS status,
                       coalesce(c.valor_pago, 0) AS pago, row_number() OVER (ORDER BY c.valor_total, c.id) AS n, count(*) OVER () AS qtd,
                       public.fn_periodo_contabil_aberto(p_tenant, c.fazenda_id, public.fn_titulo_competencia(c.data_emissao, c.created_at)) AS aberto
                  FROM contas_pagar c
                 WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NOT NULL
                   AND upper(coalesce(c.status, '')) <> 'CANCELADO'
                 ORDER BY c.valor_total, c.id
            LOOP
                v_parte := least(CASE WHEN r.n = r.qtd THEN v_ret_falta ELSE round(v_ret_alvo * r.valor / v_ret_soma, 2) END, r.valor, v_ret_falta);
                CONTINUE WHEN v_parte <= 0;
                v_ret_falta := v_ret_falta - v_parte;
                IF r.status = 'PENDENTE' AND r.pago = 0 AND r.aberto THEN
                    IF v_parte >= r.valor THEN
                        UPDATE contas_pagar SET status = 'CANCELADO', descricao = left(coalesce(descricao, '') || ' (cancelada: ' || p_motivo || ')', 300) WHERE id = r.id;
                    ELSE
                        UPDATE contas_pagar SET valor_total = round(r.valor - v_parte, 2) WHERE id = r.id;
                    END IF;
                    v_ret_abatida := v_ret_abatida + v_parte;
                ELSE
                    v_ret_guia := v_ret_guia + v_parte;
                END IF;
            END LOOP;
        END IF;
    END IF;
    v_resto := v_total - v_ret_abatida - v_ret_guia;

    FOR r IN
        SELECT c.id, c.valor_total, coalesce(c.valor_pago, 0) AS pago,
               public.fn_periodo_contabil_aberto(p_tenant, c.fazenda_id, public.fn_titulo_competencia(c.data_emissao, c.created_at)) AS aberto,
               EXISTS (SELECT 1 FROM adiantamentos_compensacoes x WHERE x.titulo_tipo = 'PAGAR' AND x.titulo_id = c.id AND NOT x.estornada)
               OR EXISTS (SELECT 1 FROM titulos_baixas b WHERE b.titulo_tipo = 'PAGAR' AND b.titulo_id = c.id AND NOT b.estornada) AS com_baixa
          FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) = 'PENDENTE'
         ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST
         FOR UPDATE OF c
    LOOP
        EXIT WHEN v_resto <= 0;
        -- CMP-01: parcela de mês fechado não é reescrita. A devolução é fato de hoje: vira crédito do fornecedor,
        -- já descontado da parcela, e o mês fechado fica como estava.
        IF NOT r.aberto THEN
            v_parte := least(v_resto, r.valor_total);
            v_comp := v_comp || jsonb_build_object('id', r.id, 'valor', v_parte, 'quita', v_parte >= r.valor_total);
            v_compensar := v_compensar + v_parte;
            v_resto := v_resto - v_parte;
            CONTINUE;
        END IF;
        CONTINUE WHEN r.pago > 0 OR r.com_baixa;
        IF v_resto >= r.valor_total THEN
            DELETE FROM approval_queue q WHERE q.tenant_id = p_tenant AND q.reference_table = 'contas_pagar'
               AND q.reference_id = r.id::text AND q.status = 'pending';
            UPDATE contas_pagar SET status = 'CANCELADO', descricao = coalesce(descricao, '') || ' (cancelada: ' || p_motivo || ')'
             WHERE id = r.id;
            v_resto := v_resto - r.valor_total;
            v_abatido := v_abatido + r.valor_total;
        ELSE
            UPDATE contas_pagar SET valor_total = round(r.valor_total - v_resto, 2) WHERE id = r.id;
            v_abatido := v_abatido + v_resto;
            v_resto := 0;
        END IF;
    END LOOP;

    IF v_resto > 0 AND v_nota.fornecedor_id IS NOT NULL THEN
        SELECT coalesce(sum(CASE WHEN upper(c.status) = 'PAGO' THEN c.valor_total ELSE coalesce(c.valor_pago, 0) END), 0)
               - coalesce((SELECT sum(d.valor_credito) FROM compras_devolucoes d WHERE d.tenant_id = p_tenant AND d.nota_id = p_nota), 0)
          INTO v_pago
          FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) <> 'CANCELADO';
        v_credito := round(greatest(least(v_resto, v_pago), 0), 2);
    END IF;

    IF v_credito + v_compensar > 0 AND v_nota.fornecedor_id IS NOT NULL THEN
        INSERT INTO adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, valor_utilizado, data, descricao, status, created_by)
        VALUES (p_tenant, v_nota.fazenda_id, v_nota.fornecedor_id, 'FORNECEDOR', 'OUTRO', v_credito + v_compensar, v_compensar, public.fn_hoje(),
                'Crédito do fornecedor - NF ' || v_nota.numero_nota || ' (' || p_motivo || ')',
                CASE WHEN v_credito > 0 THEN 'ABERTO' ELSE 'QUITADO' END, auth.uid())
        RETURNING id INTO v_adiant;
        FOR v_e IN SELECT * FROM jsonb_array_elements(v_comp) LOOP
            INSERT INTO adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
            VALUES (p_tenant, v_adiant, 'PAGAR', (v_e ->> 'id')::uuid, (v_e ->> 'valor')::numeric, (v_e ->> 'quita')::boolean, public.fn_hoje())
            RETURNING id INTO v_parc;
            INSERT INTO titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo, compensacao_id)
            VALUES (p_tenant, 'PAGAR', (v_e ->> 'id')::uuid, public.fn_hoje(), (v_e ->> 'valor')::numeric, 0, 'COMPENSACAO', v_parc);
            PERFORM public.fn_titulo_recalcula_baixas('PAGAR', (v_e ->> 'id')::uuid);
        END LOOP;
    END IF;

    -- Sobrou valor que não abateu nem virou crédito porque há parcela paga em parte: recusa tudo,
    -- para a parcela não continuar cobrando mercadoria devolvida.
    IF v_resto - v_credito > 0.01 AND EXISTS (
        SELECT 1 FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) NOT IN ('PAGO', 'CANCELADO')
           AND (coalesce(c.valor_pago, 0) > 0
             OR EXISTS (SELECT 1 FROM titulos_baixas b WHERE b.titulo_tipo = 'PAGAR' AND b.titulo_id = c.id AND NOT b.estornada)
             OR EXISTS (SELECT 1 FROM adiantamentos_compensacoes x WHERE x.titulo_tipo = 'PAGAR' AND x.titulo_id = c.id AND NOT x.estornada))) THEN
        RAISE EXCEPTION 'PAGAMENTO_PARCIAL: a nota tem parcela paga em parte. Estorne esse pagamento no Financeiro, faça a devolução e lance o pagamento de novo.';
    END IF;
    RETURN jsonb_build_object('abatido', v_abatido + v_ret_abatida, 'credito', v_credito + v_compensar, 'adiantamento_id', v_adiant,
                              'compensado', v_compensar, 'retencao_abatida', v_ret_abatida, 'retencao_nao_abatida', v_ret_guia);
END $function$;

-- FIN-09: mês fechado não interrompe a recorrência
CREATE OR REPLACE FUNCTION public.fn_recorrencias_gerar(p_tenant uuid DEFAULT NULL::uuid, p_fazendas uuid[] DEFAULT NULL::uuid[], p_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    r public.contas_recorrentes%ROWTYPE;
    v_data date;
    v_limite date := (current_date + interval '3 months')::date;
    v_meses int;
    v_valor numeric;
    v_total int := 0;
    v_emissao date;
    n int;
BEGIN
    FOR r IN
        SELECT c.* FROM public.contas_recorrentes c JOIN public.tenants t ON t.id = c.tenant_id
         WHERE c.ativo
           AND (p_tenant IS NULL OR c.tenant_id = p_tenant)
           AND (p_fazendas IS NULL OR c.fazenda_id = ANY (p_fazendas))
           AND (p_id IS NULL OR c.id = p_id)
           AND COALESCE(t.status, '') NOT IN ('somente_leitura', 'suspenso', 'cancelado')
         FOR UPDATE OF c
    LOOP
        n := 0;
        LOOP
            v_data := CASE r.unidade
                WHEN 'DIA' THEN r.inicio + n * r.intervalo
                WHEN 'SEMANA' THEN r.inicio + n * r.intervalo * 7
                ELSE (r.inicio + make_interval(months => n * r.intervalo))::date END;
            n := n + 1;
            EXIT WHEN v_data > v_limite OR (r.fim IS NOT NULL AND v_data > r.fim) OR n > 2000;
            CONTINUE WHEN r.gerado_ate IS NOT NULL AND v_data <= r.gerado_ate;
            v_meses := (extract(year FROM age(v_data, r.inicio)) * 12 + extract(month FROM age(v_data, r.inicio)))::int;
            v_valor := round(r.valor * power(1 + r.reajuste_pct / 100.0, v_meses / r.reajuste_meses), 2);
            -- mês fechado não recebe lançamento: a conta entra com a data de hoje e o vencimento original
            v_emissao := CASE WHEN v_data < public.fn_hoje() AND NOT public.fn_periodo_contabil_aberto(r.tenant_id, r.fazenda_id, v_data)
                              THEN public.fn_hoje() ELSE v_data END;
            BEGIN
                IF r.tipo = 'RECEBER' THEN
                  INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, categoria_id, descricao, valor_total,
                         data_vencimento, data_emissao, status, metodo_recebimento, centro_custo, recorrencia_id, recorrencia_data)
                  VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                          left(r.descricao, 185) || ' (' || to_char(v_data, CASE WHEN r.unidade = 'MES' THEN 'MM/YYYY' ELSE 'DD/MM/YYYY' END) || ')',
                          v_valor, v_data, v_emissao, 'PENDENTE', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                  ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                ELSE
                INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, categoria_id, descricao, valor_total,
                       data_vencimento, data_emissao, status, metodo_pagamento, centro_custo, recorrencia_id, recorrencia_data)
                VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                        left(r.descricao, 185) || ' (' || to_char(v_data, CASE WHEN r.unidade = 'MES' THEN 'MM/YYYY' ELSE 'DD/MM/YYYY' END) || ')',
                        v_valor, v_data, v_emissao, 'PENDENTE', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                END IF;
            EXCEPTION WHEN OTHERS THEN
                -- período fechado, alçada etc.: para aqui e tenta de novo na próxima geração
                RAISE WARNING 'Recorrência %: % não gerada (%).', r.id, v_data, SQLERRM;
                EXIT;
            END;
            UPDATE public.contas_recorrentes SET gerado_ate = v_data WHERE id = r.id;
            v_total := v_total + 1;
        END LOOP;
    END LOOP;
    RETURN v_total;
END $function$;

-- CMP-02: devolução reduz a compra e não é consumo; EST-06: entrada sem nota ligada ao título é estoque
CREATE OR REPLACE FUNCTION public.financeiro_dre(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_regime text DEFAULT 'COMPETENCIA'::text, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint, sem_categoria boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_r  text := upper(COALESCE(p_regime, 'COMPETENCIA'));
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
    -- venda, morte e compra de gado pertencem ao centro de custo da bovinocultura (o mesmo do título do acerto)
    v_bov boolean;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    IF v_r NOT IN ('COMPETENCIA', 'CAIXA') THEN
        RAISE EXCEPTION 'Regime inválido: use competência ou caixa.' USING ERRCODE = '22023';
    END IF;
    v_bov := v_cc IS NULL OR v_cc = 'bovinocultura';

    IF v_r = 'CAIXA' THEN
        RETURN QUERY
        WITH m AS (
            SELECT mb.data, mb.origem, mb.titulo_tipo, t.cat, t.fin, t.centro,
                   CASE WHEN mb.tipo = 'CREDITO' THEN mb.valor ELSE -mb.valor END AS v,
                   COALESCE(t.faz, b.fazenda_id) AS faz
              FROM public.movimentos_bancarios mb
              JOIN public.contas_bancarias b ON b.id = mb.conta_bancaria_id
              LEFT JOIN LATERAL (
                  SELECT k.nome AS cat, cp.financiamento_id IS NOT NULL AS fin, cp.centro_custo AS centro, cp.fazenda_id AS faz
                    FROM public.contas_pagar cp LEFT JOIN public.categorias_sistema k ON k.id = cp.categoria_id
                   WHERE mb.titulo_tipo = 'PAGAR' AND cp.id = mb.titulo_id
                  UNION ALL
                  SELECT k.nome, false, cr.centro_custo, cr.fazenda_id
                    FROM public.contas_receber cr LEFT JOIN public.categorias_sistema k ON k.id = cr.categoria_id
                   WHERE mb.titulo_tipo = 'RECEBER' AND cr.id = mb.titulo_id
              ) t ON true
             WHERE mb.tenant_id = v_t AND mb.data BETWEEN p_inicio AND p_fim
        )
        SELECT x.g, x.l, date_trunc('month', x.data::timestamp)::date, round(sum(x.v), 2), count(*), bool_or(x.sc)
          FROM (
            SELECT CASE WHEN m.titulo_tipo = 'RECEBER' THEN 'RECEITA'
                        WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'FINANCIAMENTO'
                        WHEN m.titulo_tipo = 'PAGAR' THEN 'DESPESA' ELSE 'OUTROS' END AS g,
                   CASE WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'Parcelas de financiamento'
                        WHEN m.titulo_tipo IN ('RECEBER', 'PAGAR') THEN COALESCE(NULLIF(btrim(m.cat), ''), 'Sem categoria')
                        WHEN m.origem ILIKE 'TRANSF%' THEN 'Transferências entre contas'
                        WHEN m.origem ILIKE 'ADIANT%' THEN 'Adiantamentos'
                        WHEN m.origem = 'SALDO_INICIAL' THEN 'Saldo inicial das contas'
                        ELSE 'Ajustes e liberação de crédito' END AS l,
                   m.data,
                   CASE WHEN m.titulo_tipo = 'PAGAR' THEN -m.v ELSE m.v END AS v,
                   m.titulo_tipo IN ('RECEBER', 'PAGAR') AND NOT COALESCE(m.fin, false) AND m.cat IS NULL AS sc
              FROM m
             WHERE (p_fazenda IS NULL OR m.faz = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(m.centro)), btrim(split_part(lower(m.centro), ':', 1))))
          ) x
         GROUP BY 1, 2, 3
        HAVING round(sum(x.v), 2) <> 0;
        RETURN;
    END IF;

    RETURN QUERY
    WITH rom AS (
        SELECT r.acerto_data AS data, COALESCE(r.valor_bruto, 0) + COALESCE(r.valor_bonificacoes, 0) AS bruto,
               COALESCE(r.valor_funrural, 0) AS funrural, COALESCE(r.valor_descontos, 0) AS descontos
          FROM public.romaneios r
         WHERE r.tenant_id = v_t AND r.acerto_em IS NOT NULL AND r.acerto_data BETWEEN p_inicio AND p_fim
           AND r.status NOT ILIKE 'cancelad%' AND v_bov AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
    ), nota AS (
        -- nota com título: receita pelo valor cheio; as retenções aparecem como dedução
        SELECT COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS data, COALESCE(n.valor_total, 0) AS bruto,
               COALESCE(n.funrural_retido, 0) + COALESCE(n.iss_retido, 0) + COALESCE(n.irrf_retido, 0) + COALESCE(n.csll_retido, 0)
                   + COALESCE(n.pis_retido, 0) + COALESCE(n.cofins_retido, 0) + COALESCE(n.inss_retido, 0) AS retido,
               t.cat
          FROM public.notas_saida n
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n, bool_or(v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1)))) AS cc
                          FROM public.contas_receber c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_saida_id = n.id AND upper(COALESCE(c.status, '')) <> 'CANCELADO') t ON t.n > 0 AND t.cc
         WHERE n.tenant_id = v_t AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled'
           AND COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
    ), receber AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat
          FROM public.contas_receber c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO'
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
           AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = c.romaneio_id AND r.acerto_em IS NOT NULL AND r.acerto_data IS NOT NULL)
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.id = c.nota_saida_id AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled')
    ), pagar AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat,
               (c.compra_id IS NOT NULL OR lower(btrim(COALESCE(k.nome, ''))) = 'compra de animais') AS gado,
               -- quanto da nota foi para o estoque (vira custo no consumo)
               CASE WHEN c.entrada_estoque_ids IS NOT NULL THEN 1
                    WHEN c.nota_entrada_id IS NOT NULL THEN public.fn_nota_entrada_fracao_estoque(c.nota_entrada_id)
                    ELSE 0 END AS est
          FROM public.contas_pagar c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.financiamento_id IS NULL
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
    ), devol AS (
        -- devolução que virou crédito (nota já paga ou de mês fechado): reduz a compra no mês em que foi devolvida
        SELECT (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS data, d.valor_credito AS v, t.cat,
               COALESCE((SELECT sum((e ->> 'quantidade')::numeric * i.valor_total / NULLIF(i.quantidade_estoque, 0)) FILTER (WHERE i.is_storable)
                                / NULLIF(sum((e ->> 'quantidade')::numeric * i.valor_total / NULLIF(i.quantidade_estoque, 0)), 0)
                           FROM jsonb_array_elements(CASE WHEN jsonb_typeof(d.itens) = 'array' THEN d.itens ELSE '[]'::jsonb END) e
                           JOIN public.notas_entrada_itens i ON i.id = (e ->> 'item_id')::uuid),
                        public.fn_nota_entrada_fracao_estoque(d.nota_id)) AS est
          FROM public.compras_devolucoes d
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n
                          FROM public.contas_pagar c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_entrada_id = d.nota_id AND c.tipo_retencao IS NULL
                           AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))) t ON t.n > 0
         WHERE d.tenant_id = v_t AND COALESCE(d.valor_credito, 0) > 0
           AND (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR d.fazenda_id = p_fazenda)
    ), bicho AS (
        SELECT CASE WHEN upper(a.status) IN ('VENDIDO', 'ABATIDO') THEN COALESCE(r.acerto_data, a.baixa_data) ELSE a.baixa_data END AS data,
               upper(a.status) IN ('VENDIDO', 'ABATIDO') AS venda, COALESCE(a.valor_compra, 0) AS v
          FROM public.animais a
          LEFT JOIN public.romaneios r ON r.id = a.romaneio_id AND r.acerto_em IS NOT NULL
         WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND v_bov AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
           AND upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')
    ), mov AS (
        SELECT m.data_ef AS data,
               CASE WHEN m.tipo = 'ENTRADA' THEN -1 ELSE 1 END * m.qtd_ef * COALESCE(m.custo_unitario, 0) AS v,
               CASE WHEN m.origem = 'VENDA' THEN 'CUSTO_PRODUTOS'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO', 'out') AND COALESCE(m.origem, '') = 'INVENTARIO' THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND (m.motivo ILIKE 'ajuste%' OR m.origem_destino ILIKE 'ajuste de esto%') THEN 'PERDA'
                    ELSE 'INSUMO' END AS g,
               CASE WHEN COALESCE(m.origem, '') = 'INVENTARIO' THEN 'Faltas de inventário'
                    WHEN public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'Perdas e vencimentos'
                    ELSE 'Ajustes manuais de estoque (saídas)' END AS lbl,
               COALESCE(k.nome, 'Sem categoria do produto') AS cat
          FROM (
                SELECT a.*, a.data_movimentacao AS data_ef, a.quantidade AS qtd_ef, false AS volta
                  FROM public.movimentacoes_estoque a
                 WHERE a.tenant_id = v_t AND a.data_movimentacao BETWEEN p_inicio AND p_fim
                UNION ALL
                -- saída de mês fechado estornada depois: o mês fechado não muda e a volta entra na data do estorno
                SELECT o.*, e.data_movimentacao, -e.quantidade, true
                  FROM public.movimentacoes_estoque e
                  JOIN public.movimentacoes_estoque o ON o.tenant_id = e.tenant_id
                   AND o.id = CASE WHEN e.observacao ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN substr(e.observacao, 12)::uuid END
                 WHERE e.tenant_id = v_t AND e.deleted_at IS NULL AND e.data_movimentacao BETWEEN p_inicio AND p_fim
                   AND e.observacao LIKE 'estorno_de:%' AND o.tipo IN ('SAIDA', 'CONSUMO', 'out')
                   AND public.fn_mes_ja_fechado_em(o.tenant_id, o.fazenda_id, o.data_movimentacao, e.created_at)
               ) m
          JOIN public.produtos p ON p.id = m.produto_id
          LEFT JOIN public.categorias_sistema k ON k.id = p.categoria_id
         WHERE m.deleted_at IS NULL
           AND (p_fazenda IS NULL OR m.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(m.centro_custo)), btrim(split_part(lower(m.centro_custo), ':', 1))))
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%' AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.origem, '') <> 'DEVOLUCAO_COMPRA'
           AND (
                ((m.tipo IN ('SAIDA', 'CONSUMO') OR (m.tipo = 'out' AND COALESCE(m.origem, '') = 'INVENTARIO'))
                 -- saída estornada não é consumo (a de mês fechado fica no mês dela e volta no mês do estorno)
                 AND (m.volta
                      OR NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id
                                        AND NOT public.fn_mes_ja_fechado_em(m.tenant_id, m.fazenda_id, m.data_movimentacao, x.created_at))))
             OR (m.tipo = 'ENTRADA'
                 -- devolução de trato/manejo desfeito reduz o consumo; sobra de inventário e ajuste não são perda negativa
                 AND (m.observacao LIKE 'estorno_trato_id:%' OR m.origem_destino LIKE '[ESTORNO%')
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
           )
    ), transito AS (
        SELECT (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date AS data,
               (i->>'perda_transito')::numeric * COALESCE((i->>'custo_unitario')::numeric, 0) AS v
          FROM public.transferencias_estoque t CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
         WHERE t.tenant_id = v_t AND t.status = 'RECEBIDA' AND COALESCE((i->>'perda_transito')::numeric, 0) > 0
           AND (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR t.origem_fazenda_id = p_fazenda) AND v_cc IS NULL
    ), baixa AS (
        SELECT b.data, b.titulo_tipo, b.juros_multa, b.desconto
          FROM public.titulos_baixas b
          LEFT JOIN public.contas_pagar cp ON b.titulo_tipo = 'PAGAR' AND cp.id = b.titulo_id
          LEFT JOIN public.contas_receber cr ON b.titulo_tipo = 'RECEBER' AND cr.id = b.titulo_id
         WHERE b.tenant_id = v_t AND NOT b.estornada AND b.data BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR COALESCE(cp.fazenda_id, cr.fazenda_id) = p_fazenda)
           AND (v_cc IS NULL OR lower(btrim(COALESCE(cp.centro_custo, cr.centro_custo))) = v_cc)
    ), fin AS (
        -- juro real gravado em cada parcela (valor_juros); parcela sem o dado (contrato antigo) cai na média do contrato (estimativa)
        SELECT c.data_vencimento AS data, COALESCE(c.valor_juros, COALESCE(c.valor_original, c.valor_total) * GREATEST(f.total_a_pagar - f.valor, 0) / NULLIF(f.total_a_pagar, 0)) AS v, (c.valor_juros IS NULL) AS est
          FROM public.contas_pagar c JOIN public.financiamentos f ON f.id = c.financiamento_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.data_vencimento BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
    ), tudo AS (
        SELECT 'RECEITA' AS g, 'Venda de Animais' AS l, data, bruto AS v, false AS sc FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Funrural sobre a venda de animais', data, funrural, false FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Descontos do frigorífico', data, descontos, false FROM rom
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, bruto, cat IS NULL FROM nota
        UNION ALL SELECT 'DEDUCAO', 'Retenções nas notas de saída', data, retido, false FROM nota
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, v, cat IS NULL FROM receber
        UNION ALL SELECT 'CUSTO_ANIMAIS', 'Compra dos animais vendidos', data, v, false FROM bicho WHERE venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT 'PERDA', 'Animais mortos, descartados ou extraviados (valor de compra)', data, v, false FROM bicho WHERE NOT venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT g, CASE g WHEN 'PERDA' THEN lbl WHEN 'CUSTO_PRODUTOS' THEN 'Produtos vendidos (custo médio)' ELSE cat END, data, v, false FROM mov
        UNION ALL SELECT 'PERDA', 'Perdas em trânsito entre fazendas', data, v, false FROM transito
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, v * (1 - est), cat IS NULL AND est < 1 FROM pagar WHERE NOT gado
        UNION ALL SELECT 'INFO', 'Compras de animais no período', data, v, false FROM pagar WHERE gado
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, v * est, false FROM pagar WHERE NOT gado AND est > 0
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, -v * (1 - est), cat IS NULL AND est < 1 FROM devol
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, -v * est, false FROM devol WHERE est > 0
        UNION ALL SELECT 'FIN_DESPESA', 'Juros e multas pagos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', 'Descontos concedidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Juros e multas recebidos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Descontos obtidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', CASE WHEN est THEN 'Juros de financiamentos (estimado)' ELSE 'Juros de financiamentos' END, data, v, false FROM fin
    )
    SELECT t.g, t.l, date_trunc('month', t.data::timestamp)::date, round(sum(t.v), 2), count(*), bool_or(t.sc)
      FROM tudo t
     WHERE COALESCE(t.v, 0) <> 0
     GROUP BY 1, 2, 3
    HAVING round(sum(t.v), 2) <> 0;
END $function$;

-- CMP-02: devolver não é consumir
CREATE OR REPLACE FUNCTION public.get_stock_coverage(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result jsonb;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_warehouse_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_warehouse_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a cobertura do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH consumo AS (
        SELECT m.produto_id, SUM(m.quantidade) AS q_saida
          FROM movimentacoes_estoque m
          JOIN depositos d ON d.id = m.deposito_id
         WHERE m.tenant_id = p_tenant_id
           AND m.tipo IN ('SAIDA', 'CONSUMO')
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND m.data_movimentacao >= v_hoje - 30
           AND COALESCE(m.origem, '') <> 'DEVOLUCAO_COMPRA'
           AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND (p_warehouse_id IS NULL OR m.deposito_id = p_warehouse_id)
           AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         GROUP BY m.produto_id
    ),
    cobertura AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                           JOIN depositos d2 ON d2.id = s.deposito_id AND NOT d2.de_terceiros
                          WHERE s.produto_id = p.id
                            AND (p_warehouse_id IS NULL OR s.deposito_id = p_warehouse_id)
                            AND (p_fazenda_id IS NULL OR d2.fazenda_id = p_fazenda_id)), 0) AS estoque,
               c.q_saida / 30.0 AS consumo_diario
          FROM consumo c
          JOIN produtos p ON p.id = c.produto_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND c.q_saida > 0
    )
    SELECT jsonb_agg(jsonb_build_object(
               'produto_id', produto_id, 'nome', nome, 'unidade', unidade,
               'currentStock', estoque, 'dailyConsumption', consumo_diario,
               'days', GREATEST(FLOOR(estoque / consumo_diario), 0)
           ) ORDER BY FLOOR(estoque / consumo_diario) ASC, nome)
      INTO v_result
      FROM cobertura;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- CMP-02: nem conta no giro
CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_dias_alerta integer;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    SELECT COALESCE(NULLIF((settings->>'dias_alerta_vencimento')::integer, 0), 30) INTO v_dias_alerta
      FROM tenants WHERE id = p_tenant_id;
    v_dias_alerta := COALESCE(v_dias_alerta, 30);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL AND NOT d.de_terceiros
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR d.id = p_deposito_id);

    -- Rupturas: itens com saldo (no escopo escolhido) abaixo do mínimo.
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
      LEFT JOIN public.produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.tenant_id = p.tenant_id AND pf.fazenda_id = p_fazenda_id
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(pf.estoque_minimo, p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL AND NOT d.de_terceiros
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
               AND (p_deposito_id IS NULL OR d.id = p_deposito_id)) < COALESCE(pf.estoque_minimo, p.estoque_minimo);

    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + v_dias_alerta),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL
       AND (p_deposito_id IS NULL OR l.deposito_id = p_deposito_id);

    -- Giro anualizado: consumo dos últimos 90 dias (sem transferências, estornos, perdas e ajustes).
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE', 'DEVOLUCAO_COMPRA')
       AND (CASE WHEN NULLIF(btrim(COALESCE(m.motivo, '')), '') IS NOT NULL
                 THEN upper(btrim(m.motivo)) NOT IN ('PERDA', 'VENCIMENTO', 'AJUSTE', 'DOACAO')
                      AND lower(btrim(m.motivo)) !~ '^(perda|quebra|ajuste|vencimento|doa[cç][aã]o|descarte)'
                 ELSE COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)' END)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR a.deposito_id = p_deposito_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'dias_alerta_vencimento', v_dias_alerta,
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- Consumo médio por produto (alertas e sugestão de compra): sem transferência, estorno nem devolução.
create or replace view public.vw_inventory_turnover with (security_invoker = true) as
 WITH consumption AS (
         SELECT m.produto_id,
            m.tenant_id,
            sum(m.quantidade) AS total_saidas_30d,
            (sum(m.quantidade) / 30.0) AS consumo_medio_diario_historico
           FROM public.movimentacoes_estoque m
          WHERE m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text, 'out'::text])
            AND m.data_movimentacao >= (CURRENT_DATE - '30 days'::interval)
            AND m.deleted_at IS NULL
            AND COALESCE(m.origem, '') <> 'DEVOLUCAO_COMPRA'
            AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
            AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
            AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                             WHERE e.tenant_id = m.tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
          GROUP BY m.produto_id, m.tenant_id
        )
 SELECT p.id AS produto_id,
    p.tenant_id,
    c.total_saidas_30d,
    c.consumo_medio_diario_historico,
    c.consumo_medio_diario_historico AS consumo_medio_diario_hibrido
   FROM (public.produtos p
     LEFT JOIN consumption c ON ((p.id = c.produto_id)));
