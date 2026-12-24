-- Lote 8 (FIN-18): quem muda o valor ou o favorecido de algo que passa por aprovação não pode aprovar a própria mudança.
-- Antes o item voltava para a fila, mas só o solicitante original era barrado: um aprovador podia trocar o fornecedor
-- de uma conta já aprovada e aprovar sozinho. Vale para contas a pagar e para pedido de compra.
alter table public.approval_queue add column if not exists alterado_por uuid[] not null default '{}';
comment on column public.approval_queue.alterado_por is 'Quem mudou valor, favorecido ou itens na rodada atual de aprovação; essas pessoas não decidem o item.';

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_approval_queue_prepara()'::regprocedure)) <> '4e0b9ee06ebf4783649f36bde5ffe123' then
    raise exception 'fn_approval_queue_prepara mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_conta_pagar_enfileira_aprovacao()'::regprocedure)) <> 'b6b313b97ed8dd5b06ab97e6c3f8628d' then
    raise exception 'fn_conta_pagar_enfileira_aprovacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_pedido_compra_enfileira()'::regprocedure)) <> '220aebf65e09c096389e9b55d9b7e74c' then
    raise exception 'fn_pedido_compra_enfileira mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_aprovacao_avalia(approval_queue,approval_rules,boolean)'::regprocedure)) <> '5633ae0274ebdd44aa329c23a637b5e6' then
    raise exception 'fn_aprovacao_avalia mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.aprovacao_decidir(uuid,text,text)'::regprocedure)) <> 'd8f830d74aafcf9da30c70a866af36cf' then
    raise exception 'aprovacao_decidir mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- FIN-18: grava quem alterou (só o servidor escreve)
CREATE OR REPLACE FUNCTION public.fn_approval_queue_prepara()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r public.approval_rules;
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.ciclo := 1;
        NEW.alterado_por := '{}';
        IF auth.uid() IS NOT NULL THEN NEW.solicitante_id := auth.uid(); END IF;
        IF NEW.rule_id IS NULL THEN
            r := public.fn_alcada_regra(NEW.tenant_id, NEW.type, NEW.amount);
            NEW.rule_id := r.id;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE: o que muda por aqui é do servidor; o solicitante nunca muda.
    NEW.solicitante_id := OLD.solicitante_id;
    IF NEW.amount IS DISTINCT FROM OLD.amount THEN
        r := public.fn_alcada_regra(NEW.tenant_id, NEW.type, NEW.amount);
        NEW.rule_id := r.id;
    END IF;
    -- Volta ao início (valor mudou, pedido editado, decisão revertida): nova rodada de aprovações; quem aprovou
    -- na rodada anterior pode aprovar de novo.
    IF lower(coalesce(NEW.status, '')) = 'pending' AND coalesce(NEW.current_stage, 1) = 1
       AND (lower(coalesce(OLD.status, '')) <> 'pending' OR coalesce(OLD.current_stage, 1) <> 1) THEN
        NEW.ciclo := coalesce(OLD.ciclo, 1) + 1;
    END IF;
    NEW.alterado_por := coalesce(OLD.alterado_por, '{}');
    IF coalesce(current_setting('app.aprovacao_alterou', true), '') = '1' AND auth.uid() IS NOT NULL THEN
        IF lower(coalesce(OLD.status, '')) <> 'pending' THEN
            NEW.alterado_por := ARRAY[auth.uid()];      -- rodada nova: o que os outros mudaram antes já foi aprovado
        ELSIF NOT auth.uid() = ANY (NEW.alterado_por) THEN
            NEW.alterado_por := NEW.alterado_por || auth.uid();
        END IF;
    END IF;
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_enfileira_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_valor      numeric;
    v_stages     int;
    v_email      text;
    v_item       public.approval_queue%ROWTYPE;
    v_aumentou   boolean := true;
    v_favorecido boolean := false;
    v_reativou   boolean := false;
    v_linha_ant  text;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF upper(coalesce(NEW.status, '')) = 'CANCELADO' THEN
            IF upper(coalesce(OLD.status, '')) <> 'CANCELADO' THEN
                PERFORM public.fn_conta_pagar_larga_aprovacao(NEW.tenant_id, NEW.id, NEW.grupo_parcelas, false);
            END IF;
            RETURN NEW;
        END IF;
        IF upper(coalesce(NEW.status, '')) = 'PAGO' THEN
            RETURN NEW;
        END IF;
        -- valor_original é o compromisso; valor_total vira saldo a cada baixa parcial e volta no estorno dela.
        v_aumentou  := coalesce(NEW.valor_original, NEW.valor_total, 0) > coalesce(OLD.valor_original, OLD.valor_total, 0)
                       OR (NEW.grupo_parcelas IS NOT NULL AND NEW.grupo_parcelas IS DISTINCT FROM OLD.grupo_parcelas);
        -- Quem recebe também é aprovado: trocar o fornecedor ou o boleto já informado reabre. Preencher o boleto pela
        -- primeira vez não reabre (é o normal: ele costuma chegar depois da aprovação).
        v_linha_ant  := regexp_replace(coalesce(OLD.linha_digitavel, ''), '\D', '', 'g');
        v_favorecido := NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
                        OR (v_linha_ant <> '' AND regexp_replace(coalesce(NEW.linha_digitavel, ''), '\D', '', 'g') <> v_linha_ant);
        v_reativou   := upper(coalesce(OLD.status, '')) = 'CANCELADO';
        IF NOT (v_aumentou OR v_favorecido OR v_reativou) THEN
            RETURN NEW;
        END IF;
    END IF;

    -- Nota de entrada, compra de animais, financiamento e Frota também passam pela alçada (decisão do dono,
    -- 09/12/2026): todos nascem PENDENTE e quem decide o pagamento é a baixa, que fica bloqueada até aprovar.
    -- Parcelado: um item só, no valor do compromisso inteiro, somado das parcelas que existem (o nº de parcelas
    -- gravado em cada uma só fica certo depois da última).
    IF NEW.grupo_parcelas IS NOT NULL THEN
        SELECT coalesce(sum(coalesce(c.valor_original, c.valor_total)), 0) INTO v_valor
          FROM public.contas_pagar c
         WHERE c.tenant_id = NEW.tenant_id AND c.grupo_parcelas = NEW.grupo_parcelas
           AND upper(coalesce(c.status, '')) <> 'CANCELADO';
    ELSE
        v_valor := coalesce(NEW.valor_original, NEW.valor_total, 0);
    END IF;

    SELECT max(r.stages) INTO v_stages
      FROM public.approval_rules r
     WHERE r.tenant_id = NEW.tenant_id
       AND r.module = 'Contas a Pagar'
       AND coalesce(r.active, false)
       AND coalesce(r.min_amount, 0) <= v_valor
       AND (r.max_amount IS NULL OR r.max_amount >= v_valor);

    SELECT q.* INTO v_item
      FROM public.approval_queue q
     WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
       AND (q.reference_id = NEW.id::text
            OR (NEW.grupo_parcelas IS NOT NULL
                AND q.reference_id IN (SELECT c.id::text FROM public.contas_pagar c
                                        WHERE c.tenant_id = NEW.tenant_id AND c.grupo_parcelas = NEW.grupo_parcelas)))
     ORDER BY (q.status = 'pending') DESC, q.created_at DESC
     LIMIT 1;

    IF v_item.id IS NOT NULL THEN
        IF NOT (v_favorecido
                OR (v_reativou AND v_item.status = 'rejected' AND v_item.rejected_reason = 'Título cancelado.')
                OR (v_stages IS NOT NULL AND coalesce(v_item.amount, 0) < v_valor)) THEN
            RETURN NEW;
        END IF;
        PERFORM set_config('app.aprovacao_alterou', '1', true);
        IF v_item.status = 'pending' AND coalesce(v_item.current_stage, 1) = 1 THEN
            -- Ninguém decidiu ainda: o aprovador só passa a ver o valor atual (sem novo aviso a cada parcela).
            UPDATE public.approval_queue
               SET amount = v_valor, total_stages = coalesce(v_stages, total_stages)
             WHERE id = v_item.id;
        ELSE
            INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
            VALUES (NEW.tenant_id, v_item.id, v_item.ciclo, coalesce(v_item.current_stage, 1), 'reverted', auth.uid(),
                    CASE WHEN v_favorecido THEN 'Fornecedor ou boleto alterado depois da decisão.'
                         WHEN v_reativou THEN 'Título reativado.'
                         ELSE 'Valor aumentado depois da decisão.' END);
            UPDATE public.approval_queue
               SET amount = v_valor, status = 'pending', current_stage = 1, total_stages = coalesce(v_stages, total_stages),
                   approved_by = NULL, approved_at = NULL, rejected_reason = NULL
             WHERE id = v_item.id;
        END IF;
        PERFORM set_config('app.aprovacao_alterou', '', true);
        RETURN NEW;
    END IF;

    -- Sem item: só entra na fila quem foi lançado ou aumentou (título antigo, de antes da regra, não é puxado por
    -- uma simples correção de fornecedor).
    IF v_stages IS NULL OR NOT v_aumentou THEN
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();

    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Contas a Pagar', NEW.id::text, 'contas_pagar',
         coalesce(NEW.descricao, 'Nova Conta a Pagar'), coalesce(v_email, 'Sistema'), v_valor,
         'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_compra_enfileira()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_stages integer;
    v_email  text;
    v_q      record;
BEGIN
    -- Pedido cancelado: o item que aguardava decisão sai da fila.
    IF TG_OP = 'UPDATE' AND NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
        FOR v_q IN SELECT id, current_stage, ciclo FROM public.approval_queue
                    WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
                      AND reference_id = NEW.id::text AND status = 'pending'
        LOOP
            INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
            VALUES (NEW.tenant_id, v_q.id, v_q.ciclo, coalesce(v_q.current_stage, 1), 'rejected', auth.uid(), 'Pedido cancelado.');
            UPDATE public.approval_queue SET status = 'rejected', rejected_reason = 'Pedido cancelado.' WHERE id = v_q.id;
        END LOOP;
        RETURN NEW;
    END IF;

    IF NEW.status IS DISTINCT FROM 'pending_approval' THEN
        RETURN NEW;
    END IF;
    v_stages := public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens));
    IF v_stages <= 0 THEN
        RETURN NEW;
    END IF;

    SELECT id, amount INTO v_q FROM public.approval_queue
     WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
       AND reference_id = NEW.id::text AND status = 'pending'
     LIMIT 1;
    IF FOUND THEN
        -- Pedido aguardando que foi editado: o aprovador passa a ver o valor atual e a aprovação recomeça.
        IF TG_OP = 'UPDATE' AND (NEW.valor_total IS DISTINCT FROM OLD.valor_total
                                 OR NEW.itens IS DISTINCT FROM OLD.itens
                                 OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
                                 OR coalesce(v_q.amount, 0) IS DISTINCT FROM public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens)) THEN
            PERFORM set_config('app.aprovacao_alterou', '1', true);
            UPDATE public.approval_queue
               SET amount = public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens), current_stage = 1, total_stages = v_stages,
                   description = 'Pedido ' || coalesce(NEW.numero_pedido, '')
             WHERE id = v_q.id;
            PERFORM set_config('app.aprovacao_alterou', '', true);
        END IF;
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();
    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Pedidos de Compra', NEW.id::text, 'pedidos_compra',
         'Pedido ' || coalesce(NEW.numero_pedido, ''), coalesce(lower(v_email), 'Sistema'),
         public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens), 'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_aprovacao_avalia(q approval_queue, r approval_rules, p_unico boolean)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_uid   uuid := auth.uid();
    v_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
    v_perm  text;
    v_prof  text;
    v_ok    boolean := true;
BEGIN
    IF v_uid IS NULL THEN RETURN NULL; END IF;

    v_perm := public.fn_aprovacao_modulo_perm(q.type);
    IF NOT public.fn_pode_modulo(v_perm, CASE WHEN v_perm = 'admin_config' THEN 'write' ELSE 'approve' END) THEN
        RETURN NULL;
    END IF;
    -- quem lançou não aprova (salvo regra com autoaprovação ou empresa de uma pessoa)
    IF NOT (coalesce(r.permite_autoaprovacao, false) OR p_unico) THEN
        IF v_uid = ANY (coalesce(q.alterado_por, '{}'))
           OR (q.solicitante_id IS NOT NULL AND q.solicitante_id = v_uid)
           OR (q.solicitante_id IS NULL AND v_email <> '' AND lower(coalesce(q.requester, '')) = v_email) THEN
            RETURN NULL;
        END IF;
    END IF;
    -- quem já aprovou uma etapa desta rodada não aprova a seguinte
    IF NOT p_unico AND EXISTS (SELECT 1 FROM public.approval_decisions d
                                WHERE d.queue_id = q.id AND d.ciclo = q.ciclo
                                  AND d.decision = 'approved' AND d.decided_by = v_uid) THEN
        RETURN NULL;
    END IF;

    v_prof := public.fn_aprovacao_aprovador_etapa(r, q.current_stage);
    IF v_prof LIKE 'user\_%' THEN
        v_ok := substr(v_prof, 6) = v_uid::text;
    ELSIF v_prof LIKE 'cargo\_%' THEN
        v_ok := EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.cargo_id::text = substr(v_prof, 7));
    END IF;
    IF v_ok THEN RETURN 'aprovador'; END IF;

    IF public.fn_aprovacao_prazo(q, r) < now() AND public.fn_pode_modulo('admin_config', 'write') THEN
        RETURN 'escalonada';
    END IF;
    RETURN NULL;
END
$function$;

CREATE OR REPLACE FUNCTION public.aprovacao_decidir(p_queue_id uuid, p_decisao text, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    q         public.approval_queue%ROWTYPE;
    v_regra   public.approval_rules;
    v_dec     text := lower(btrim(coalesce(p_decisao, '')));
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_perm    text;
    v_uid     uuid := auth.uid();
    v_email   text := lower(coalesce(auth.jwt() ->> 'email', ''));
    v_membro  boolean;
    v_unico   boolean;
    v_auto_ok boolean;
    v_solic   boolean;
    v_ap      jsonb;
    v_prof    text;
    v_ok      boolean := true;
    v_nome    text;
    v_novo_st text;
    v_novo_et int;
    v_assumida boolean := false;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Acesso negado: entre no sistema para decidir aprovações.' USING ERRCODE = '42501';
    END IF;
    IF v_dec NOT IN ('approved', 'rejected', 'reverted') THEN
        RAISE EXCEPTION 'Decisão inválida: use aprovar, recusar ou reverter.';
    END IF;

    SELECT * INTO q FROM public.approval_queue WHERE id = p_queue_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(q.tenant_id) THEN
        RAISE EXCEPTION 'Item de aprovação não encontrado.';
    END IF;

    -- Quem decide é gente da própria empresa: o acesso de suporte vê, mas não decide o dinheiro do cliente.
    SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.tenant_id = q.tenant_id) INTO v_membro;
    IF NOT v_membro THEN
        RAISE EXCEPTION 'Acesso negado: as aprovações são decididas pelos aprovadores da própria empresa.' USING ERRCODE = '42501';
    END IF;

    v_perm := public.fn_aprovacao_modulo_perm(q.type);
    IF NOT public.fn_pode_modulo(v_perm, CASE WHEN v_perm = 'admin_config' THEN 'write' ELSE 'approve' END) THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não tem permissão para aprovar este tipo de item (%).', q.type
            USING ERRCODE = '42501';
    END IF;

    IF v_dec IN ('approved', 'rejected') AND lower(coalesce(q.status, '')) <> 'pending' THEN
        RAISE EXCEPTION 'Este item já foi decidido. Atualize a lista.';
    END IF;
    IF v_dec = 'reverted' AND lower(coalesce(q.status, '')) NOT IN ('approved', 'rejected') THEN
        RAISE EXCEPTION 'Só dá para reverter um item já aprovado ou recusado.';
    END IF;
    IF v_dec = 'reverted' THEN
        -- Documento que já andou (pedido recebido, título pago) não volta para a fila: a reversão não teria efeito.
        IF q.reference_table = 'pedidos_compra' AND q.reference_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           AND EXISTS (SELECT 1 FROM public.pedidos_compra p WHERE p.id = q.reference_id::uuid AND p.status IN ('partial', 'received')) THEN
            RAISE EXCEPTION 'O pedido já foi recebido (nota lançada): a aprovação não pode mais ser revertida.';
        END IF;
        IF q.reference_table = 'contas_pagar' AND q.reference_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           AND EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.id = q.reference_id::uuid AND upper(coalesce(c.status, '')) = 'PAGO') THEN
            RAISE EXCEPTION 'O título já foi pago: a aprovação não pode mais ser revertida.';
        END IF;
    END IF;
    IF v_dec IN ('rejected', 'reverted') AND (v_motivo IS NULL OR length(v_motivo) < 3) THEN
        RAISE EXCEPTION 'Informe o motivo (mínimo de 3 caracteres).';
    END IF;

    -- regra que vale para o item (a gravada na fila; se ela foi apagada, a que cobre o valor hoje)
    IF q.rule_id IS NOT NULL THEN
        SELECT a.* INTO v_regra FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
    END IF;
    IF v_regra.id IS NULL THEN
        v_regra := public.fn_alcada_regra(q.tenant_id, q.type, q.amount);
    END IF;

    -- Quem lançou não aprova (nem o administrador). Exceções explícitas: a regra permite a autoaprovação, ou a
    -- empresa tem uma única pessoa (senão ninguém conseguiria aprovar).
    SELECT count(*) <= 1 INTO v_unico FROM public.profiles WHERE tenant_id = q.tenant_id;
    v_auto_ok := coalesce(v_regra.permite_autoaprovacao, false) OR v_unico;
    v_solic := (q.solicitante_id IS NOT NULL AND q.solicitante_id = v_uid)
            OR (q.solicitante_id IS NULL AND v_email <> '' AND lower(coalesce(q.requester, '')) = v_email);
    IF v_uid = ANY (coalesce(q.alterado_por, '{}')) AND NOT v_auto_ok THEN
        RAISE EXCEPTION 'Você alterou o valor, o favorecido ou os itens deste lançamento nesta rodada. Outra pessoa precisa decidir.'
            USING ERRCODE = '42501';
    END IF;
    IF v_solic AND NOT v_auto_ok THEN
        RAISE EXCEPTION 'Quem lançou o documento não pode aprovar, recusar ou reverter a própria alçada. Peça a outro aprovador.'
            USING ERRCODE = '42501';
    END IF;

    IF v_dec = 'approved' THEN
        -- Quem já aprovou uma etapa anterior nesta rodada não aprova a seguinte.
        IF NOT v_unico AND EXISTS (SELECT 1 FROM public.approval_decisions d
                                    WHERE d.queue_id = q.id AND d.ciclo = q.ciclo
                                      AND d.decision = 'approved' AND d.decided_by = v_uid) THEN
            RAISE EXCEPTION 'Você já aprovou uma etapa anterior deste item. A próxima etapa precisa de outra pessoa.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    -- Aprovador indicado na regra para a etapa atual (usuário ou cargo); em branco = qualquer um com a ação aprovar.
    IF v_dec IN ('approved', 'rejected') AND v_regra.id IS NOT NULL AND jsonb_typeof(v_regra.approvers) = 'array' THEN
        SELECT e INTO v_ap
          FROM jsonb_array_elements(v_regra.approvers) e
         WHERE nullif(e ->> 'level', '')::int = coalesce(q.current_stage, 1)
         LIMIT 1;
        v_prof := nullif(btrim(coalesce(v_ap ->> 'profile', '')), '');
        IF v_prof LIKE 'user\_%' THEN
            v_ok := substr(v_prof, 6) = v_uid::text;
            IF NOT v_ok THEN
                SELECT coalesce(p.full_name, p.email) INTO v_nome FROM public.profiles p
                 WHERE p.id::text = substr(v_prof, 6) AND p.tenant_id = q.tenant_id;
            END IF;
        ELSIF v_prof LIKE 'cargo\_%' THEN
            v_ok := EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.cargo_id::text = substr(v_prof, 7));
            IF NOT v_ok THEN
                SELECT c.nome INTO v_nome FROM public.cargos c
                 WHERE c.id::text = substr(v_prof, 7) AND c.tenant_id = q.tenant_id;
            END IF;
        END IF;
        -- Escalonamento: passado o SLA da etapa sem decisão, a administração da empresa assume a etapa.
        IF NOT v_ok AND public.fn_aprovacao_prazo(q, v_regra) < now() AND public.fn_pode_modulo('admin_config', 'write') THEN
            v_ok := true;
            v_assumida := true;
        END IF;
        IF NOT v_ok THEN
            RAISE EXCEPTION 'Esta etapa (% de %) é do aprovador definido na regra: %.',
                coalesce(q.current_stage, 1), coalesce(q.total_stages, 1), coalesce(v_nome, 'outra pessoa ou cargo')
                USING ERRCODE = '42501';
        END IF;
    END IF;

    INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
    VALUES (q.tenant_id, q.id, q.ciclo, coalesce(q.current_stage, 1), v_dec, v_uid,
            CASE WHEN v_assumida
                 THEN btrim(coalesce(v_motivo || ' ', '') || '[etapa assumida pela administração: prazo do aprovador vencido]')
                 ELSE v_motivo END);

    IF v_dec = 'approved' THEN
        IF coalesce(q.current_stage, 1) < coalesce(q.total_stages, 1) THEN
            v_novo_st := 'pending';
            v_novo_et := coalesce(q.current_stage, 1) + 1;
            UPDATE public.approval_queue SET current_stage = v_novo_et, approved_by = v_uid WHERE id = q.id;
        ELSE
            v_novo_st := 'approved';
            v_novo_et := coalesce(q.current_stage, 1);
            UPDATE public.approval_queue SET status = 'approved', approved_by = v_uid, approved_at = now() WHERE id = q.id;
        END IF;
    ELSIF v_dec = 'rejected' THEN
        v_novo_st := 'rejected';
        v_novo_et := coalesce(q.current_stage, 1);
        UPDATE public.approval_queue SET status = 'rejected', rejected_reason = v_motivo WHERE id = q.id;
    ELSE
        v_novo_st := 'pending';
        v_novo_et := 1;
        UPDATE public.approval_queue
           SET status = 'pending', current_stage = 1, approved_by = NULL, approved_at = NULL, rejected_reason = NULL
         WHERE id = q.id;
    END IF;

    RETURN jsonb_build_object('id', q.id, 'status', v_novo_st, 'etapa', v_novo_et, 'total_etapas', coalesce(q.total_stages, 1));
END
$function$;
