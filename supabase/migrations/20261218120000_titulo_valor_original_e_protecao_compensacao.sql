-- PCT-08 / INT-03 (= FIN-05) + INT-05 + COM-08 — Adiantamento compensado não some do título nem do DRE.
--
-- INT-03/FIN-05: a compensação parcial reescrevia contas_*.valor_total (virava o saldo) e a que quitava gravava o
--   valor da última compensação. DRE, faturamento por cliente e custo por lote perdiam a parte adiantada.
--   Agora o título guarda o VALOR ORIGINAL (valor_original). valor_total continua sendo "o que falta pagar/receber"
--   (carteira, aging e baixa não mudam); a competência (DRE) lê COALESCE(valor_original, valor_total).
-- INT-05/COM-08: título com compensação não estornada não pode ser apagado nem cancelado (por nenhuma rotina);
--   a nota de entrada recusa a exclusão com mensagem própria.
--
-- Rodar DEPOIS de 20261218110000 (a regra nova de período não barra o reparo abaixo). Idempotente.
-- Conferência antes de aplicar (devem dar 0): compensações órfãs
--   select count(*) from adiantamentos_compensacoes c where c.titulo_tipo = 'PAGAR'   and not exists (select 1 from contas_pagar t   where t.id = c.titulo_id);
--   select count(*) from adiantamentos_compensacoes c where c.titulo_tipo = 'RECEBER' and not exists (select 1 from contas_receber t where t.id = c.titulo_id);

-- 1) Coluna e reparo dos dados existentes.
ALTER TABLE public.contas_pagar   ADD COLUMN IF NOT EXISTS valor_original numeric;
ALTER TABLE public.contas_receber ADD COLUMN IF NOT EXISTS valor_original numeric;

-- valor_original NULL significa "igual ao valor_total" (os leitores usam COALESCE(valor_original, valor_total)).
-- O reparo mexe só nos títulos que têm compensação não estornada, os únicos em que os dois valores diferem:
--   * compensação parcial (não quitou): valor_total de hoje é o saldo; o original soma as compensações;
--   * quitado por compensação: valor_total = valor da última compensação; as parciais anteriores somam de volta.
-- Não varre a tabela inteira de propósito: há título legado com situação fora da restrição
-- (contas_pagar_status_chk, ex.: 'ATRASADO'), e qualquer UPDATE nessa linha seria recusado.
-- app.fin_baixa = '1' só durante o reparo, para o gatilho de título baixado/de período não barrar.
DO $reparo$
BEGIN
    PERFORM set_config('app.fin_baixa', '1', true);
    UPDATE public.contas_pagar t
       SET valor_original = round(t.valor_total + COALESCE((
             SELECT sum(c.valor) FROM public.adiantamentos_compensacoes c
              WHERE c.titulo_tipo = 'PAGAR' AND c.titulo_id = t.id AND NOT c.estornada AND NOT c.quitou_titulo), 0), 2)
     WHERE t.valor_original IS NULL
       AND EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes c
                    WHERE c.titulo_tipo = 'PAGAR' AND c.titulo_id = t.id AND NOT c.estornada);
    UPDATE public.contas_receber t
       SET valor_original = round(t.valor_total + COALESCE((
             SELECT sum(c.valor) FROM public.adiantamentos_compensacoes c
              WHERE c.titulo_tipo = 'RECEBER' AND c.titulo_id = t.id AND NOT c.estornada AND NOT c.quitou_titulo), 0), 2)
     WHERE t.valor_original IS NULL
       AND EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes c
                    WHERE c.titulo_tipo = 'RECEBER' AND c.titulo_id = t.id AND NOT c.estornada);
    PERFORM set_config('app.fin_baixa', '', true);
END $reparo$;

-- 2) Gatilho: o valor original acompanha o valor digitado (criação ou edição); compensação e estorno
--    (app.fin_baixa = '1') mexem só em valor_total e não tocam no original.
CREATE OR REPLACE FUNCTION public.fn_titulo_valor_original()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.valor_original := NEW.valor_total;
    ELSIF COALESCE(current_setting('app.fin_baixa', true), '') <> '1'
          AND NEW.valor_total IS DISTINCT FROM OLD.valor_total THEN
        NEW.valor_original := NEW.valor_total;
    END IF;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_titulo_valor_original ON public.contas_pagar;
CREATE TRIGGER trg_titulo_valor_original BEFORE INSERT OR UPDATE OF valor_total ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_valor_original();
DROP TRIGGER IF EXISTS trg_titulo_valor_original ON public.contas_receber;
CREATE TRIGGER trg_titulo_valor_original BEFORE INSERT OR UPDATE OF valor_total ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_valor_original();

-- 3) compensar_adiantamento: igual ao corpo vivo, mas garante o valor original antes de mexer no valor_total.
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tt     text := upper(COALESCE(p_titulo_tipo, ''));
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    a        public.adiantamentos%ROWTYPE;
    t        record;
    v_resta  numeric;
    v_quita  boolean;
    v_parc   uuid;
BEGIN
    IF v_tt NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode compensar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor a compensar deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data da compensação não pode ser futura.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO a FROM public.adiantamentos WHERE id = p_adiantamento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status <> 'ABERTO' THEN RAISE EXCEPTION 'Este adiantamento não tem saldo (situação: %).', lower(a.status) USING ERRCODE = '22023'; END IF;
    IF (a.tipo = 'CLIENTE') <> (v_tt = 'RECEBER') THEN
        RAISE EXCEPTION 'Adiantamento de % só compensa título a %.', lower(a.tipo), CASE WHEN a.tipo = 'CLIENTE' THEN 'receber' ELSE 'pagar' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(a.valor - a.valor_utilizado, 2) THEN
        RAISE EXCEPTION 'O valor excede o saldo do adiantamento (saldo R$ %).', public.fmt_brl(a.valor - a.valor_utilizado) USING ERRCODE = '22023';
    END IF;

    IF v_tt = 'RECEBER' THEN
        SELECT id, descricao, valor_total, status, cliente_id AS parceiro INTO t FROM public.contas_receber WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT id, descricao, valor_total, status, fornecedor_id AS parceiro INTO t FROM public.contas_pagar WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título está % e não pode receber compensação.', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;
    IF t.parceiro IS DISTINCT FROM a.parceiro_id THEN
        RAISE EXCEPTION 'O título pertence a outro %.', CASE WHEN a.tipo = 'CLIENTE' THEN 'cliente' ELSE 'fornecedor' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(t.valor_total, 2) THEN
        RAISE EXCEPTION 'O valor excede o em aberto do título (R$ %).', public.fmt_brl(t.valor_total) USING ERRCODE = '22023';
    END IF;

    v_resta := round(t.valor_total - v_valor, 2);
    v_quita := v_resta = 0;
    PERFORM set_config('app.fin_baixa', '1', true);
    IF v_tt = 'RECEBER' THEN
        IF v_quita THEN
            UPDATE public.contas_receber SET status = 'RECEBIDO', data_recebimento = (v_data::text || ' 12:00:00-03')::timestamptz,
                   valor_baixado = 0, valor_original = COALESCE(valor_original, valor_total), valor_total = v_valor WHERE id = p_titulo;
        ELSE
            UPDATE public.contas_receber SET valor_original = COALESCE(valor_original, valor_total), valor_total = v_resta WHERE id = p_titulo;
        END IF;
    ELSE
        IF v_quita THEN
            UPDATE public.contas_pagar SET status = 'PAGO', data_pagamento = (v_data::text || ' 12:00:00-03')::timestamptz,
                   valor_baixado = 0, valor_original = COALESCE(valor_original, valor_total), valor_total = v_valor WHERE id = p_titulo;
        ELSE
            UPDATE public.contas_pagar SET valor_original = COALESCE(valor_original, valor_total), valor_total = v_resta WHERE id = p_titulo;
        END IF;
    END IF;
    PERFORM set_config('app.fin_baixa', '', true);

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $function$;

-- 4) INT-05: título com compensação não estornada não é apagado nem cancelado.
CREATE OR REPLACE FUNCTION public.fn_titulo_com_compensacao_protegido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGAR' ELSE 'RECEBER' END;
BEGIN
    -- No UPDATE só interessa a mudança de situação para CANCELADO.
    IF TG_OP = 'UPDATE' AND NOT (upper(COALESCE(NEW.status, '')) = 'CANCELADO' AND upper(COALESCE(OLD.status, '')) <> 'CANCELADO') THEN
        RETURN NEW;
    END IF;
    IF EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes c
                WHERE c.titulo_tipo = v_tipo AND c.titulo_id = OLD.id AND NOT c.estornada) THEN
        RAISE EXCEPTION 'TITULO_COM_ADIANTAMENTO: este título tem adiantamento compensado. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.'
            USING ERRCODE = '22023';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $function$;

DROP TRIGGER IF EXISTS trg_titulo_com_compensacao_protegido ON public.contas_pagar;
CREATE TRIGGER trg_titulo_com_compensacao_protegido BEFORE DELETE OR UPDATE OF status ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_com_compensacao_protegido();
DROP TRIGGER IF EXISTS trg_titulo_com_compensacao_protegido ON public.contas_receber;
CREATE TRIGGER trg_titulo_com_compensacao_protegido BEFORE DELETE OR UPDATE OF status ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_com_compensacao_protegido();

-- 5) COM-08: excluir a nota recusa com mensagem própria quando há compensação nas parcelas.
--    (corpo vivo de rpc_excluir_nota_entrada + o bloco NOTA_COM_COMPENSACAO)
CREATE OR REPLACE FUNCTION public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_prods uuid[];
  v_contas uuid[];
  v_pref text;
  v_mesmo_forn int;
  v_mesmo_num int;
  v_p uuid;
  v_c numeric;
  v_res jsonb;
  v_estornos int := 0;
begin
  if not (
    auth_helpers.is_saas_admin()
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
  end if;

  select array_agg(distinct produto_id) into v_prods
    from notas_entrada_itens where nota_id = p_nota_id and produto_id is not null;

  -- Parcelas: pelo vínculo; notas antigas (sem vínculo) pelo texto da descrição, só quando o
  -- número não se repete para o mesmo fornecedor.
  v_pref := 'NF ' || v_nota.numero_nota || ' - Parcela';
  select count(*) into v_mesmo_forn from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.fornecedor_id is not distinct from v_nota.fornecedor_id
     and n2.numero_nota = v_nota.numero_nota;
  select array_agg(c.id) into v_contas from contas_pagar c
   where c.tenant_id = p_tenant_id
     and (
       c.nota_entrada_id = p_nota_id
       or (c.nota_entrada_id is null
           and c.fornecedor_id is not distinct from v_nota.fornecedor_id
           and left(c.descricao, length(v_pref)) = v_pref
           and v_mesmo_forn = 1)
     );

  if exists (
    select 1 from contas_pagar c where c.id = any(v_contas) and upper(coalesce(c.status, '')) = 'PAGO'
  ) then
    raise exception 'Não é possível excluir a nota: existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.';
  end if;

  if exists (
    select 1 from adiantamentos_compensacoes c
     where c.tenant_id = p_tenant_id and c.titulo_tipo = 'PAGAR'
       and c.titulo_id = any(v_contas) and not c.estornada
  ) then
    raise exception 'NOTA_COM_COMPENSACAO: há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
      using errcode = '22023';
  end if;

  -- Estoque: contra-lançamento. Se já foi consumido, o servidor recusa e nada é excluído.
  v_res := estornar_movimentacoes_por_origem(
    p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8), 'ENTRADA');
  v_estornos := coalesce((v_res->>'movimentacoes_estornadas')::int, 0);

  -- Formato antigo (sem o id na origem) só quando o número é único no tenant.
  select count(*) into v_mesmo_num from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.numero_nota = v_nota.numero_nota;
  if v_mesmo_num <= 1 then
    v_res := estornar_movimentacoes_por_origem(
      p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota, 'ENTRADA');
    v_estornos := v_estornos + coalesce((v_res->>'movimentacoes_estornadas')::int, 0);
  end if;

  delete from contas_pagar where id = any(v_contas) and tenant_id = p_tenant_id;
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

  -- O pedido volta a "liberado" (sem notas) ou "recebido parcial", conforme o que restou.
  if v_nota.pedido_id is not null then
    perform public.fn_pedido_recalcula_status(p_tenant_id, v_nota.pedido_id);
  end if;

  -- "Custo da última compra" volta para a compra anterior (ou para o custo médio).
  foreach v_p in array coalesce(v_prods, '{}'::uuid[]) loop
    select i.custo_unitario_estoque into v_c
      from notas_entrada_itens i join notas_entrada n on n.id = i.nota_id
     where i.tenant_id = p_tenant_id and i.produto_id = v_p
     order by n.data_entrada desc nulls last, n.created_at desc
     limit 1;
    if v_c is null then
      select nullif(custo_medio, 0) into v_c from produtos where id = v_p and tenant_id = p_tenant_id;
    end if;
    if v_c is not null then
      update produtos set custo_ultima_compra = v_c, custo_padrao = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$function$;

-- 6) Custo por lote (competência): a parte já abatida por adiantamento conta como paga/recebida; o que falta
--    continua em aberto. Mesmo corpo vivo, com a soma das compensações não estornadas de cada título.
CREATE OR REPLACE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric, custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH desp AS (
        SELECT x.l, sum(CASE WHEN x.st = 'PAGO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.comp END) pago,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st, COALESCE(c.valor_baixado, c.valor_total) vb, c.valor_total vt, k.comp
              FROM public.contas_pagar c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor), 0) comp FROM public.adiantamentos_compensacoes z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status, COALESCE(c.valor_baixado, c.valor_total) * r.percentual / 100, c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor), 0) comp FROM public.adiantamentos_compensacoes z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(CASE WHEN x.st = 'RECEBIDO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.comp END) recebido,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st, COALESCE(c.valor_baixado, c.valor_total) vb, c.valor_total vt, k.comp
              FROM public.contas_receber c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor), 0) comp FROM public.adiantamentos_compensacoes z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status, COALESCE(c.valor_baixado, c.valor_total) * r.percentual / 100, c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor), 0) comp FROM public.adiantamentos_compensacoes z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'RECEBER'
          ) x GROUP BY x.l
    )
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'),
           round(COALESCE(d.pago, 0) + COALESCE(d.aberto, 0), 2),
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0), 2),
           CASE WHEN (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO') > 0
                THEN round((COALESCE(d.pago, 0) + COALESCE(d.aberto, 0))
                           / (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'), 2) END,
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0), 2),
           round(COALESCE(d.aberto, 0), 2)
      FROM public.lotes l
      LEFT JOIN desp d ON d.l = l.id
      LEFT JOIN rec r ON r.l = l.id
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.l IS NOT NULL OR r.l IS NOT NULL)
     ORDER BY 5 DESC;
END $function$;
