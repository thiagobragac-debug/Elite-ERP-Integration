-- Lote 9 (exploração do encarregado): ajuste do tanque com o saldo de agora, não com o do dia do fechamento.
-- Abastecimento guardado sem sinal que sobe depois do fechamento já baixa o diesel do estoque. O ajuste usava a diferença
-- fotografada quando o fechamento foi salvo e baixava o mesmo diesel outra vez.
-- 1) A tela mostra a diferença com o saldo atual até o fim do período enquanto o ajuste não foi gerado.
-- 2) Gerar o ajuste recalcula, trava o fechamento (dois toques não geram dois) e guarda o saldo usado.
-- 3) O fechamento fica na fazenda do tanque (na visão global nascia sem fazenda).
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.frota_bomba_ajustar(uuid)', 'e36715649f45c54800a87688be2b37d0'),
    ('public.fn_frota_bomba_valida()', '06c15aa521f4b03981b8efa4aa1fe59f')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

create or replace function public.frota_bomba_saldo_atual(p_fechamento uuid)
 returns numeric
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select public.fn_frota_saldo_deposito_em(f.tenant_id, f.deposito_id, f.produto_id, f.data_fim)
    from public.frota_bomba_fechamentos f
   where f.id = p_fechamento and f.produto_id is not null
     and (auth.uid() is null or f.tenant_id = auth_helpers.get_auth_tenant() or auth_helpers.suporte_sessao_vigente(f.tenant_id));
$function$;
revoke all on function public.frota_bomba_saldo_atual(uuid) from public, anon;
grant execute on function public.frota_bomba_saldo_atual(uuid) to authenticated, service_role;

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
            COALESCE(( SELECT sum(m.quantidade) AS sum
                   FROM movimentacoes_estoque m
                  WHERE ((m.tenant_id = f.tenant_id) AND (m.deposito_id = f.deposito_id) AND ((f.produto_id IS NULL) OR (m.produto_id = f.produto_id)) AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'out'::text])) AND (m.deleted_at IS NULL) AND (m.observacao ~~ 'abastecimento_id:%'::text) AND (m.data_movimentacao >= f.data_inicio) AND (m.data_movimentacao <= f.data_fim) AND (NOT (EXISTS ( SELECT 1
                           FROM movimentacoes_estoque e
                          WHERE ((e.tenant_id = m.tenant_id) AND (e.observacao = ('estorno_de:'::text || (m.id)::text)))))))), (0)::numeric) AS litros_estoque,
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
        END AS situacao_fisica
   FROM base b;

CREATE OR REPLACE FUNCTION public.frota_bomba_ajustar(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    f record;
    v_dif numeric;
    v_custo numeric;
    v_mov uuid;
    v_tol numeric;
BEGIN
    SELECT * INTO f FROM public.frota_bomba_fechamentos WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Fechamento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF auth.uid() IS NOT NULL THEN
        IF f.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(f.tenant_id) THEN
            RAISE EXCEPTION 'Acesso Negado: fechamento de outro cliente.' USING ERRCODE = '42501';
        END IF;
        IF NOT public.fn_pode_modulo('frota', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar o fechamento da bomba.' USING ERRCODE = '42501';
        END IF;
    END IF;
    IF f.ajuste_movimentacao_id IS NOT NULL THEN
        RAISE EXCEPTION 'Este fechamento já teve o estoque ajustado.' USING ERRCODE = '22023';
    END IF;
    IF f.produto_id IS NULL OR f.saldo_fisico IS NULL OR f.saldo_sistema IS NULL THEN
        RAISE EXCEPTION 'Informe o combustível e o saldo medido no tanque antes de gerar o ajuste.' USING ERRCODE = '22023';
    END IF;

    -- o que entrou depois do fechamento (abastecimento que subiu atrasado) já está no saldo de agora
    f.saldo_sistema := public.fn_frota_saldo_deposito_em(f.tenant_id, f.deposito_id, f.produto_id, f.data_fim);
    v_dif := round(f.saldo_fisico - f.saldo_sistema, 3);
    v_tol := (f.tolerancia_pct / 100.0) * GREATEST(f.saldo_fisico, f.saldo_sistema);
    IF abs(v_dif) <= v_tol THEN
        RAISE EXCEPTION 'A diferença está dentro da tolerância (% %%): não há o que ajustar. Se havia diferença antes, foram lançamentos do período que chegaram depois.', f.tolerancia_pct USING ERRCODE = '22023';
    END IF;

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        UPDATE public.frota_bomba_fechamentos
           SET ocorrencia_em = now(), ocorrencia_por = auth.uid()
         WHERE id = p_id;
        RETURN jsonb_build_object('success', true, 'ajustado', false, 'ocorrencia', true, 'diferenca', v_dif);
    END IF;

    SELECT COALESCE(NULLIF(s.custo_medio, 0), NULLIF(p.custo_medio, 0), 0) INTO v_custo
      FROM public.produtos p
      LEFT JOIN public.saldos_estoque s ON s.produto_id = p.id AND s.deposito_id = f.deposito_id
     WHERE p.id = f.produto_id LIMIT 1;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
        origem_destino, responsavel, observacao, custo_unitario
    ) VALUES (
        f.tenant_id, f.fazenda_id, f.produto_id, f.deposito_id,
        CASE WHEN v_dif < 0 THEN 'SAIDA' ELSE 'ENTRADA' END, abs(v_dif), f.data_fim,
        'Ajuste de Estoque', 'Fechamento da bomba', 'ajuste_bomba:' || f.id::text, COALESCE(v_custo, 0)
    ) RETURNING id INTO v_mov;

    UPDATE public.frota_bomba_fechamentos SET ajuste_movimentacao_id = v_mov, saldo_sistema = f.saldo_sistema, ocorrencia_em = NULL WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'ajustado', true, 'movimentacao_id', v_mov, 'diferenca', v_dif);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_bomba_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_dep record;
    v_prev record;
    v_next record;
    v_muda_periodo boolean;
    v_excecao boolean;
BEGIN
    SELECT d.tipo, d.nome, d.fazenda_id INTO v_dep FROM public.depositos d WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tanque inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    NEW.fazenda_id := COALESCE(v_dep.fazenda_id, NEW.fazenda_id);
    IF TG_OP = 'UPDATE' AND NEW.deposito_id IS DISTINCT FROM OLD.deposito_id THEN
        RAISE EXCEPTION 'O fechamento não muda de tanque: exclua e lance de novo.' USING ERRCODE = '22023';
    END IF;
    IF TG_OP = 'INSERT' AND v_dep.tipo IS DISTINCT FROM 'Tanque' THEN
        RAISE EXCEPTION '"%" não é um tanque: o fechamento da bomba vale só para depósitos do tipo Tanque.', v_dep.nome USING ERRCODE = '22023';
    END IF;
    IF NEW.data_fim > v_hoje THEN
        RAISE EXCEPTION 'O período não pode terminar no futuro (%).', to_char(NEW.data_fim, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.produto_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.produtos p WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Combustível inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.saldo_fisico IS NOT NULL AND NEW.produto_id IS NULL THEN
        RAISE EXCEPTION 'Informe qual combustível foi medido no tanque.' USING ERRCODE = '22023';
    END IF;

    v_muda_periodo := TG_OP = 'INSERT'
        OR NEW.data_inicio IS DISTINCT FROM OLD.data_inicio OR NEW.data_fim IS DISTINCT FROM OLD.data_fim
        OR NEW.leitura_inicial IS DISTINCT FROM OLD.leitura_inicial OR NEW.leitura_final IS DISTINCT FROM OLD.leitura_final;

    IF EXISTS (SELECT 1 FROM public.frota_bomba_fechamentos f
                WHERE f.deposito_id = NEW.deposito_id AND f.tenant_id = NEW.tenant_id
                  AND f.id IS DISTINCT FROM NEW.id
                  AND daterange(f.data_inicio, f.data_fim, '[]') && daterange(NEW.data_inicio, NEW.data_fim, '[]')) THEN
        RAISE EXCEPTION 'Já existe fechamento deste tanque que se sobrepõe a %–%.',
            to_char(NEW.data_inicio, 'DD/MM/YYYY'), to_char(NEW.data_fim, 'DD/MM/YYYY') USING ERRCODE = '23P01';
    END IF;

    NEW.observacao := NULLIF(btrim(COALESCE(NEW.observacao, '')), '');

    IF v_muda_periodo THEN
        -- Só o último fechamento do tanque pode ser alterado (os seguintes dependem da leitura final dele).
        IF TG_OP = 'UPDATE' AND EXISTS (SELECT 1 FROM public.frota_bomba_fechamentos f
                                         WHERE f.deposito_id = NEW.deposito_id AND f.tenant_id = NEW.tenant_id
                                           AND f.id <> NEW.id AND f.data_inicio > OLD.data_fim) THEN
            RAISE EXCEPTION 'Há fechamento posterior deste tanque: só o último pode ter período ou leituras alterados.' USING ERRCODE = '22023';
        END IF;

        -- exceção da sequência (troca de bomba/medidor): explicação + permissão de exclusão em Frota
        v_excecao := NEW.observacao IS NOT NULL
                     AND (auth.uid() IS NULL OR public.fn_pode_modulo('frota', 'delete'));

        SELECT f.data_fim, f.leitura_final INTO v_prev
          FROM public.frota_bomba_fechamentos f
         WHERE f.deposito_id = NEW.deposito_id AND f.tenant_id = NEW.tenant_id
           AND f.id IS DISTINCT FROM NEW.id AND f.data_fim < NEW.data_inicio
         ORDER BY f.data_fim DESC LIMIT 1;
        IF FOUND THEN
            IF NEW.data_inicio <> v_prev.data_fim + 1 AND NOT v_excecao THEN
                RAISE EXCEPTION 'SEQUENCIA_BOMBA: o fechamento anterior terminou em %; este precisa começar em %. Períodos sem fechamento escondem desvio de combustível. Se houve um motivo (ex.: troca da bomba), explique nas observações — exige permissão de exclusão em Frota.',
                    to_char(v_prev.data_fim, 'DD/MM/YYYY'), to_char(v_prev.data_fim + 1, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            IF NEW.leitura_inicial <> v_prev.leitura_final AND NOT v_excecao THEN
                RAISE EXCEPTION 'SEQUENCIA_BOMBA: a leitura inicial (%) precisa ser igual à leitura final do fechamento anterior (%). Se trocou a bomba ou o medidor, explique nas observações — exige permissão de exclusão em Frota.',
                    NEW.leitura_inicial, v_prev.leitura_final USING ERRCODE = '22023';
            END IF;
        END IF;

        SELECT f.data_inicio, f.leitura_inicial INTO v_next
          FROM public.frota_bomba_fechamentos f
         WHERE f.deposito_id = NEW.deposito_id AND f.tenant_id = NEW.tenant_id
           AND f.id IS DISTINCT FROM NEW.id AND f.data_inicio > NEW.data_fim
         ORDER BY f.data_inicio LIMIT 1;
        IF FOUND AND NOT v_excecao AND (NEW.data_fim + 1 <> v_next.data_inicio OR NEW.leitura_final <> v_next.leitura_inicial) THEN
            RAISE EXCEPTION 'SEQUENCIA_BOMBA: este fechamento precisa terminar em % na leitura % para encaixar no seguinte. Se houve um motivo, explique nas observações — exige permissão de exclusão em Frota.',
                to_char(v_next.data_inicio - 1, 'DD/MM/YYYY'), v_next.leitura_inicial USING ERRCODE = '22023';
        END IF;
    END IF;

    -- saldo do sistema no ato (fotografia): do combustível no tanque até o fim do período
    IF NEW.produto_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.data_fim IS DISTINCT FROM OLD.data_fim
            OR NEW.produto_id IS DISTINCT FROM OLD.produto_id OR NEW.saldo_sistema IS NULL) THEN
        NEW.saldo_sistema := public.fn_frota_saldo_deposito_em(NEW.tenant_id, NEW.deposito_id, NEW.produto_id, NEW.data_fim);
    ELSIF NEW.produto_id IS NULL THEN
        NEW.saldo_sistema := NULL;
    END IF;
    RETURN NEW;
END;
$function$;
