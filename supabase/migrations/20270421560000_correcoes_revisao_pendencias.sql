-- Correções da revisão independente das travas de 22/12 (definições lidas do banco vivo).
-- 1) cancelar pedido falhava quando o recálculo devolvia a solicitação para "aprovada";
-- 2) mensagem do lote de reprodução podia mostrar o brinco de outra organização;
-- 3) limite global do formulário de contato subiu de 60 para 300 por hora.

CREATE OR REPLACE FUNCTION public.fn_solicitacao_compra_exige_approve()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_decide boolean;
begin
  if auth.uid() is null then
    return new;
  end if;
  -- Quem abriu o pedido é gravado pelo banco e não muda.
  if tg_op = 'INSERT' then
    new.criado_por := auth.uid();
  else
    new.criado_por := old.criado_por;
    -- Recálculo automático (pedido gerado ou cancelado) não é decisão: mantém quem aprovou.
    if current_setting('tauze.solicitacao_recalculo', true) = '1'
       and old.status in ('approved', 'ordered') and new.status in ('approved', 'ordered') then
      new.decidido_por := old.decidido_por;
      new.decidido_em := old.decidido_em;
      return new;
    end if;
    -- EST-01: mudou o que foi aprovado (ou recusado), volta para aprovação.
    if old.status in ('approved', 'rejected') and new.status = old.status
       and (new.titulo, new.valor_estimado, new.itens, new.departamento, new.descricao, new.fazenda_id)
           is distinct from (old.titulo, old.valor_estimado, old.itens, old.departamento, old.descricao, old.fazenda_id) then
      new.status := 'pending';
      new.decidido_por := null;
      new.decidido_em := null;
      new.motivo_decisao := null;
      return new;
    end if;
  end if;
  v_decide := new.status in ('approved', 'rejected')
              and new.status is distinct from (case when tg_op = 'UPDATE' then old.status else 'pending' end);
  if not v_decide then
    -- Sem decisão: quem decidiu e quando não se grava pela API.
    if tg_op = 'UPDATE' then
      new.decidido_por := old.decidido_por;
      new.decidido_em := old.decidido_em;
    else
      new.decidido_por := null;
      new.decidido_em := null;
    end if;
    return new;
  end if;
  if not (auth_helpers.is_saas_admin() or fn_pode_modulo('compras', 'approve')) then
    raise exception 'Acesso negado: seu perfil não tem permissão para aprovar ou recusar solicitações de compra.';
  end if;
  -- EST-02: quem abriu o pedido não o aprova (administrador pode, para quem trabalha sozinho).
  if new.status = 'approved' and tg_op = 'UPDATE' and old.criado_por = auth.uid()
     and not exists (select 1 from public.profiles p
                      where p.id = auth.uid() and upper(p.role::text) in ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN')) then
    raise exception 'SEGREGACAO: quem abriu a solicitação não pode aprová-la. Peça a outro aprovador.' using errcode = '42501';
  end if;
  -- A autoria da decisão é de quem decidiu, não do que o navegador mandou.
  new.decidido_por := auth.uid();
  new.decidido_em := now();
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.fn_solicitacao_recalcula(p_solicitacao_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_sol record; v_falta boolean;
BEGIN
  IF p_solicitacao_id IS NULL THEN RETURN; END IF;
  SELECT id, status, itens INTO v_sol FROM solicitacoes_compra WHERE id = p_solicitacao_id AND tenant_id = p_tenant_id;
  IF NOT FOUND OR v_sol.status NOT IN ('approved', 'ordered') THEN
    RETURN;
  END IF;
  IF jsonb_typeof(v_sol.itens) <> 'array' OR jsonb_array_length(v_sol.itens) = 0 THEN
    RETURN;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_sol.itens) si
     WHERE nullif(si->>'produto_id', '') IS NULL OR NOT EXISTS (
       SELECT 1 FROM pedidos_compra p, jsonb_array_elements(coalesce(p.itens, '[]'::jsonb)) pi
        WHERE p.solicitacao_id = p_solicitacao_id AND p.tenant_id = p_tenant_id
          AND p.status NOT IN ('cancelled', 'canceled', 'rejected', 'pending_approval')
          AND pi->>'produto_id' = si->>'produto_id')
  ) INTO v_falta;
  PERFORM set_config('tauze.solicitacao_recalculo', '1', true);
  IF NOT v_falta AND v_sol.status = 'approved' THEN
    UPDATE solicitacoes_compra SET status = 'ordered' WHERE id = v_sol.id AND tenant_id = p_tenant_id;
  ELSIF v_falta AND v_sol.status = 'ordered' THEN
    UPDATE solicitacoes_compra SET status = 'approved' WHERE id = v_sol.id AND tenant_id = p_tenant_id;
  END IF;
  PERFORM set_config('tauze.solicitacao_recalculo', '', true);
END $function$;

CREATE OR REPLACE FUNCTION public.register_reproduction_events_batch(p_eventos jsonb, p_insert_payload jsonb)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_total INT := 0;
    v_brinco TEXT;
BEGIN
    IF p_eventos IS NULL OR jsonb_typeof(p_eventos) <> 'array' OR jsonb_array_length(p_eventos) = 0 THEN
        RAISE EXCEPTION 'Nenhum evento informado para o lote.';
    END IF;
    IF jsonb_array_length(p_eventos) > 5000 THEN
        RAISE EXCEPTION 'Lote muito grande (máximo 5.000 matrizes por lançamento).';
    END IF;

    BEGIN
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_eventos)
    LOOP
        PERFORM public.register_reproduction_event(
            v_item - 'animal_id',
            (v_item->>'animal_id')::UUID,
            v_item->>'resultado',
            '[]'::jsonb,
            p_insert_payload,
            NULL
        );
        v_total := v_total + 1;
    END LOOP;
    EXCEPTION WHEN OTHERS THEN
        -- BOV-B-02: nada é gravado; a mensagem diz qual matriz barrou o lote
        SELECT a.brinco INTO v_brinco FROM public.animais a WHERE a.id = (v_item->>'animal_id')::UUID
           AND auth_helpers.pode_acessar_tenant(a.tenant_id);
        RAISE EXCEPTION 'Matriz %: %', COALESCE(v_brinco, '?'), SQLERRM USING ERRCODE = SQLSTATE;
    END;

    RETURN v_total;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_lead_protege()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_headers json;
  v_ip text;
BEGIN
  NEW.name := btrim(NEW.name);
  NEW.email := lower(btrim(NEW.email));

  IF char_length(NEW.name) NOT BETWEEN 1 AND 120
     OR char_length(NEW.email) > 160
     OR NEW.email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
    RAISE EXCEPTION 'Confira o nome e o e-mail informados.' USING ERRCODE = 'P0001';
  END IF;
  IF char_length(COALESCE(NEW.phone, '')) > 30
     OR char_length(COALESCE(NEW.company_name, '')) > 160
     OR char_length(COALESCE(NEW.notes, '')) > 2100
     OR char_length(COALESCE(NEW.consent_version, '')) > 20 THEN
    RAISE EXCEPTION 'Um dos campos está grande demais.' USING ERRCODE = 'P0001';
  END IF;

  -- o visitante não escolhe situação nem datas
  NEW.status := 'Pendente';
  NEW.created_at := now();
  NEW.consent_at := CASE WHEN NEW.consent_version IS NULL THEN NULL ELSE now() END;

  v_headers := NULLIF(current_setting('request.headers', true), '')::json;
  v_ip := COALESCE(
    NULLIF(btrim(v_headers ->> 'cf-connecting-ip'), ''),
    NULLIF(btrim(split_part(v_headers ->> 'x-forwarded-for', ',', 1)), '')
  );
  NEW.ip_hash := CASE WHEN v_ip IS NULL THEN NULL ELSE md5(v_ip) END;

  -- serializa a contagem para envios simultâneos não passarem juntos
  PERFORM pg_advisory_xact_lock(hashtext('saas_leads_limite'));

  IF (SELECT count(*) FROM saas_leads
       WHERE created_at > now() - interval '1 hour' AND lower(email) = NEW.email) >= 3
     OR (NEW.ip_hash IS NOT NULL AND (SELECT count(*) FROM saas_leads
       WHERE created_at > now() - interval '1 hour' AND ip_hash = NEW.ip_hash) >= 5)
     OR (SELECT count(*) FROM saas_leads WHERE created_at > now() - interval '1 hour') >= 300 THEN
    RAISE EXCEPTION 'Recebemos muitos envios agora há pouco. Tente novamente mais tarde.'
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$function$;
