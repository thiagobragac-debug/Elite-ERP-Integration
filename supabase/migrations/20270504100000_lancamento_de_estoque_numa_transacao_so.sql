-- Lote 14 (EST-04): um lançamento com itens para a mesma fazenda e para outra é gravado inteiro ou não é gravado.
-- Antes a tela fazia uma chamada por destino: se a segunda falhasse, a primeira ficava gravada e o usuário repetia tudo.
CREATE OR REPLACE FUNCTION public.registrar_lancamento_estoque(p_payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_diretos jsonb;
    v_res     jsonb;
    v_itens   jsonb := '[]'::jsonb;
    g         record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_payloads IS NULL OR jsonb_typeof(p_payloads) <> 'array' OR jsonb_array_length(p_payloads) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item à movimentação.';
    END IF;

    CREATE TEMP TABLE IF NOT EXISTS _lanc_estoque (n int, item jsonb, transito boolean) ON COMMIT DROP;
    TRUNCATE _lanc_estoque;
    -- Transferência para depósito de outra fazenda não é instantânea: vai em trânsito até o recebimento.
    INSERT INTO _lanc_estoque
    SELECT e.ord, e.item,
           COALESCE(e.item ->> 'tipo' = 'TRANSFERENCIA' AND o.fazenda_id IS DISTINCT FROM d.fazenda_id AND d.fazenda_id IS NOT NULL, false)
      FROM jsonb_array_elements(p_payloads) WITH ORDINALITY AS e(item, ord)
      LEFT JOIN public.depositos o ON o.id = NULLIF(e.item ->> 'deposito_id', '')::uuid AND o.tenant_id = v_tenant
      LEFT JOIN public.depositos d ON d.id = NULLIF(e.item ->> 'deposito_destino_id', '')::uuid AND d.tenant_id = v_tenant;

    SELECT jsonb_agg(item ORDER BY n) INTO v_diretos FROM _lanc_estoque WHERE NOT transito;
    IF v_diretos IS NOT NULL THEN
        v_res := public.registrar_movimentacoes_estoque(v_diretos);
        IF NOT COALESCE((v_res ->> 'success')::boolean, false) THEN
            RAISE EXCEPTION '%', COALESCE(v_res ->> 'error', 'Erro ao registrar a movimentação.');
        END IF;
        v_itens := v_itens || COALESCE(v_res -> 'itens', '[]'::jsonb);
    END IF;

    FOR g IN SELECT jsonb_agg(item ORDER BY n) AS itens FROM _lanc_estoque WHERE transito
              GROUP BY item ->> 'deposito_id', item ->> 'deposito_destino_id' ORDER BY min(n) LOOP
        v_res := public.enviar_transferencia_estoque(g.itens);
        IF NOT COALESCE((v_res ->> 'success')::boolean, false) THEN
            RAISE EXCEPTION '%', COALESCE(v_res ->> 'error', 'Erro ao enviar a transferência.');
        END IF;
        v_itens := v_itens || jsonb_build_array(v_res);
    END LOOP;

    RETURN jsonb_build_object('success', true, 'itens', v_itens);
END;
$function$;
REVOKE ALL ON FUNCTION public.registrar_lancamento_estoque(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_lancamento_estoque(jsonb) TO authenticated, service_role;

-- EST-05: material conferido que ainda não tem nota fica fora do saldo; quem compra e quem usa precisa ver isso.
CREATE OR REPLACE VIEW public.vw_recebimentos_sem_nota WITH (security_invoker = true) AS
SELECT r.tenant_id, r.fazenda_id, r.id AS recebimento_id, r.pedido_id, p.numero_pedido, r.data_recebimento,
       (public.fn_hoje() - r.data_recebimento) AS dias, i.produto_id, pr.nome AS produto, pr.unidade, i.deposito_id,
       sum(i.quantidade) AS quantidade
  FROM public.recebimentos_compra r
  JOIN public.recebimentos_compra_itens i ON i.recebimento_id = r.id
  JOIN public.produtos pr ON pr.id = i.produto_id
  LEFT JOIN public.pedidos_compra p ON p.id = r.pedido_id
 WHERE r.status = 'PENDENTE' AND r.nota_id IS NULL AND i.quantidade > 0
 GROUP BY r.tenant_id, r.fazenda_id, r.id, r.pedido_id, p.numero_pedido, r.data_recebimento, i.produto_id, pr.nome, pr.unidade, i.deposito_id;
REVOKE ALL ON public.vw_recebimentos_sem_nota FROM PUBLIC, anon;
GRANT SELECT ON public.vw_recebimentos_sem_nota TO authenticated, service_role;

do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_alertas_operacionais_push()', '3e3cd6ebc3b218df294ede144e21065d')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_alertas_operacionais_push()
 RETURNS TABLE(tenant_id uuid, user_id uuid, corpo text, url text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth_helpers', 'auth'
AS $function$
#variable_conflict use_column
DECLARE
    u record;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_antes text := current_setting('request.jwt.claims', true);
    v_faz uuid[];
    v_car int; v_est int; v_man int; v_rec int;
    v_partes text[];
BEGIN
    FOR u IN SELECT DISTINCT s.user_id, s.tenant_id
               FROM push_subscriptions s
               JOIN profiles p ON p.id = s.user_id AND p.tenant_id = s.tenant_id
               JOIN auth.users au ON au.id = s.user_id AND (au.banned_until IS NULL OR au.banned_until <= now())
    LOOP
        -- as permissões são resolvidas como se fosse o próprio usuário
        PERFORM set_config('request.jwt.claims',
                           jsonb_build_object('sub', u.user_id, 'role', 'authenticated', 'aal', 'aal2')::text, true);
        IF auth_helpers.tenant_suspenso() THEN CONTINUE; END IF;
        v_faz := auth_helpers.fazendas_do_usuario();
        v_car := 0; v_est := 0; v_man := 0; v_rec := 0;

        IF public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
            SELECT count(*) INTO v_car FROM (
                SELECT c.animal_id FROM public.fn_animais_em_carencia_abate(u.tenant_id, v_hoje) c
                  JOIN animais a ON a.id = c.animal_id AND a.tenant_id = u.tenant_id AND a.deleted_at IS NULL
                   AND upper(a.status) IN ('ATIVO', 'QUARENTENA') AND (v_faz IS NULL OR a.fazenda_id = ANY (v_faz))
                 GROUP BY c.animal_id HAVING max(c.liberacao) = v_hoje) x;
        END IF;
        IF public.fn_pode_modulo('logistica', 'read') THEN
            SELECT count(*) INTO v_est FROM produtos p
             WHERE p.tenant_id = u.tenant_id AND p.deleted_at IS NULL AND p.is_active IS NOT FALSE
               AND p.estoque_minimo > 0 AND COALESCE(p.estoque_atual, 0) < p.estoque_minimo
               AND (v_faz IS NULL OR p.fazenda_id IS NULL OR p.fazenda_id = ANY (v_faz));
            -- EST-05: chegou, foi conferido e ainda não entrou no saldo (falta lançar a nota)
            SELECT count(*) INTO v_rec FROM recebimentos_compra r
             WHERE r.tenant_id = u.tenant_id AND r.status = 'PENDENTE' AND r.nota_id IS NULL
               AND r.data_recebimento <= v_hoje - 2
               AND (v_faz IS NULL OR r.fazenda_id IS NULL OR r.fazenda_id = ANY (v_faz));
        END IF;
        IF public.fn_pode_modulo('frota', 'read') THEN
            SELECT count(DISTINCT v.maquina_id) INTO v_man FROM vw_frota_plano_preventivo v
             WHERE v.tenant_id = u.tenant_id AND v.ativo AND v.situacao = 'VENCIDA' AND v.os_aberta_id IS NULL
               AND v.maquina_status IS DISTINCT FROM 'inactive'
               AND (v_faz IS NULL OR v.fazenda_id = ANY (v_faz));
        END IF;

        v_partes := ARRAY[]::text[];
        IF v_car > 0 THEN v_partes := v_partes || format(CASE WHEN v_car = 1 THEN '%s animal no último dia de carência' ELSE '%s animais no último dia de carência' END, v_car); END IF;
        IF v_est > 0 THEN v_partes := v_partes || format(CASE WHEN v_est = 1 THEN '%s produto abaixo do estoque mínimo' ELSE '%s produtos abaixo do estoque mínimo' END, v_est); END IF;
        IF v_man > 0 THEN v_partes := v_partes || format(CASE WHEN v_man = 1 THEN '%s máquina com revisão vencida' ELSE '%s máquinas com revisão vencida' END, v_man); END IF;
        IF v_rec > 0 THEN v_partes := v_partes || format(CASE WHEN v_rec = 1 THEN '%s recebimento esperando a nota (fora do saldo)' ELSE '%s recebimentos esperando a nota (fora do saldo)' END, v_rec); END IF;
        IF cardinality(v_partes) > 0 THEN
            tenant_id := u.tenant_id; user_id := u.user_id;
            corpo := array_to_string(v_partes, ' · ');
            url := CASE WHEN v_car > 0 THEN '/bovinocultura/sanidade'
                        WHEN v_man > 0 THEN '/frota/manutencao'
                        WHEN v_est = 0 AND v_rec > 0 THEN '/estoque/recebimento' ELSE '/estoque' END;
            RETURN NEXT;
        END IF;
    END LOOP;
    PERFORM set_config('request.jwt.claims', COALESCE(v_antes, ''), true);
END $function$;
