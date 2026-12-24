-- Lote 8 (FIN-17, decisão do dono em 24/12/2026): adiantamento a fornecedor segue a mesma regra de aprovação de Contas a Pagar.
-- Antes o dinheiro saía da conta na hora, em qualquer valor. Agora, acima do limite da regra, vira um pedido: entra na
-- Central de Aprovações e só depois de aprovado alguém confirma o pagamento, com a data e a conta de saída.
-- O pedido fica em tabela própria: quem lê adiantamentos (LCDPR, contabilidade, posição, saldo) só enxerga dinheiro que
-- já saiu. Adiantamento recebido de cliente e valor abaixo do limite seguem como antes.
create table if not exists public.adiantamentos_solicitacoes (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants(id) on delete cascade,
  fazenda_id        uuid references public.fazendas(id),
  parceiro_id       uuid not null references public.parceiros(id),
  valor             numeric not null check (valor > 0),
  data_prevista     date not null,
  conta_bancaria_id uuid not null references public.contas_bancarias(id),
  contrato_id       uuid references public.contratos(id),
  descricao         text,
  situacao          text not null default 'AGUARDANDO' check (situacao in ('AGUARDANDO', 'APROVADO', 'RECUSADO', 'PAGO', 'CANCELADO')),
  motivo            text,
  adiantamento_id   uuid references public.adiantamentos(id),
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now(),
  constraint adiantamentos_solicitacoes_pago_chk check ((situacao = 'PAGO') = (adiantamento_id is not null))
);
comment on table public.adiantamentos_solicitacoes is 'Adiantamento a fornecedor que depende de aprovação. Só vira adiantamento (e mexe no banco) ao ser pago.';
create index if not exists idx_adiant_solic_tenant on public.adiantamentos_solicitacoes (tenant_id, situacao);
create index if not exists idx_adiant_solic_parceiro on public.adiantamentos_solicitacoes (parceiro_id);
create index if not exists idx_adiant_solic_fazenda on public.adiantamentos_solicitacoes (fazenda_id);

alter table public.adiantamentos_solicitacoes enable row level security;
revoke all on public.adiantamentos_solicitacoes from public, anon, authenticated;
grant select on public.adiantamentos_solicitacoes to authenticated;
create policy adiantamentos_solicitacoes_select on public.adiantamentos_solicitacoes for select to authenticated
  using (auth_helpers.is_saas_admin() or (tenant_id = auth_helpers.get_auth_tenant() and public.fn_pode_modulo('financeiro', 'read')));
create policy bloqueio_suspensao on public.adiantamentos_solicitacoes as restrictive for all to authenticated
  using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()));
create policy restricao_fazenda on public.adiantamentos_solicitacoes as restrictive for all to authenticated
  using (fazenda_id is null or (select auth_helpers.fazendas_do_usuario()) is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]))
  with check (fazenda_id is null or (select auth_helpers.fazendas_do_usuario()) is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy suporte_restringe_super_admin on public.adiantamentos_solicitacoes as restrictive for all to authenticated
  using ((not (select auth_helpers.is_saas_admin())) or tenant_id = (select auth_helpers.get_auth_tenant()) or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]))
  with check ((not (select auth_helpers.is_saas_admin())) or tenant_id = (select auth_helpers.get_auth_tenant()) or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));
create trigger a00_restricao_fazenda before insert or delete or update on public.adiantamentos_solicitacoes
  for each row execute function public.fn_restricao_fazenda_gatilho();
create trigger tr_audit_elite after insert or delete or update on public.adiantamentos_solicitacoes
  for each row execute function public.process_audit_log();

do $guarda$
begin
  if md5(pg_get_functiondef('public.registrar_adiantamento(uuid,text,numeric,date,uuid,text,uuid,uuid)'::regprocedure)) <> 'e8be243bc32ee1df0221285103760904' then
    raise exception 'registrar_adiantamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_pode_ver_aprovacao(text)'::regprocedure)) <> '6afd84b64fdbc232e8f295b9d2043d85' then
    raise exception 'fn_pode_ver_aprovacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_auditoria_entidades_visiveis()'::regprocedure)) <> 'de7ed291211aaf3f027552140697d06d' then
    raise exception 'fn_auditoria_entidades_visiveis mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- Lança o adiantamento e o movimento do banco. Interna: as validações ficam em quem chama.
CREATE OR REPLACE FUNCTION public.fn_adiantamento_lancar(p_tenant uuid, p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text, p_contrato uuid, p_fazenda uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id   uuid := gen_random_uuid();
    v_mov  uuid := gen_random_uuid();
    v_nome text;
BEGIN
    SELECT nome INTO v_nome FROM public.parceiros WHERE id = p_parceiro AND tenant_id = p_tenant;
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (id, tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_mov, p_tenant, p_conta, p_data, CASE WHEN p_tipo = 'CLIENTE' THEN 'CREDITO' ELSE 'DEBITO' END, p_valor,
            left(CASE WHEN p_tipo = 'CLIENTE' THEN 'Adiantamento recebido: ' ELSE 'Adiantamento pago: ' END || COALESCE(v_nome, 'parceiro'), 200),
            'ADIANTAMENTO', 'ADIANTAMENTO', v_id);
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN p_tipo = 'CLIENTE' THEN p_valor ELSE -p_valor END, 2)
     WHERE id = p_conta AND tenant_id = p_tenant;
    PERFORM set_config('app.fin_saldo', '', true);
    INSERT INTO public.adiantamentos (id, tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, conta_bancaria_id, movimento_id, contrato_id, descricao)
    VALUES (v_id, p_tenant, p_fazenda, p_parceiro, p_tipo, 'DINHEIRO', p_valor, p_data, p_conta, v_mov, p_contrato, NULLIF(btrim(p_descricao), ''));
    RETURN v_id;
END
$function$;
REVOKE ALL ON FUNCTION public.fn_adiantamento_lancar(uuid, uuid, text, numeric, date, uuid, text, uuid, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text DEFAULT NULL::text, p_contrato uuid DEFAULT NULL::uuid, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_id     uuid;
    v_nome   text;
    r        public.approval_rules;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda);

    IF v_tipo NOT IN ('CLIENTE', 'FORNECEDOR') THEN RAISE EXCEPTION 'Tipo de adiantamento inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor do adiantamento deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data do adiantamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    SELECT nome INTO v_nome FROM public.parceiros WHERE id = p_parceiro AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cliente/fornecedor não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) do adiantamento.' USING ERRCODE = '22023'; END IF;
    IF p_contrato IS NOT NULL THEN
        PERFORM 1 FROM public.contratos WHERE id = p_contrato AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    END IF;

    -- FIN-17: acima do limite, o dinheiro só sai depois da aprovação (mesma regra de Contas a Pagar).
    IF v_tipo = 'FORNECEDOR' THEN
        r := public.fn_alcada_regra(v_tenant, 'Contas a Pagar', v_valor);
        IF r.id IS NOT NULL THEN
            INSERT INTO public.adiantamentos_solicitacoes (tenant_id, fazenda_id, parceiro_id, valor, data_prevista, conta_bancaria_id, contrato_id, descricao)
            VALUES (v_tenant, p_fazenda, p_parceiro, v_valor, v_data, p_conta, p_contrato, NULLIF(btrim(p_descricao), '')) RETURNING id INTO v_id;
            INSERT INTO public.approval_queue (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
                                               status, current_stage, total_stages)
            VALUES (v_tenant, p_fazenda, 'Contas a Pagar', v_id::text, 'adiantamentos_solicitacoes',
                    left('Adiantamento a fornecedor: ' || COALESCE(v_nome, 'fornecedor') || COALESCE(' (' || NULLIF(btrim(p_descricao), '') || ')', ''), 300),
                    COALESCE((SELECT u.email FROM auth.users u WHERE u.id = auth.uid()), 'Sistema'), v_valor, 'pending', 1, COALESCE(r.stages, 1));
            RETURN jsonb_build_object('id', v_id, 'valor', v_valor, 'aguardando_aprovacao', true);
        END IF;
    END IF;

    v_id := public.fn_adiantamento_lancar(v_tenant, p_parceiro, v_tipo, v_valor, v_data, p_conta, p_descricao, p_contrato, p_fazenda);
    RETURN jsonb_build_object('id', v_id, 'valor', v_valor);
END $function$;

-- A situação do pedido acompanha a decisão. Pago ou cancelado não volta para a fila.
CREATE OR REPLACE FUNCTION public.fn_aprovacao_atualiza_adiantamento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_sit text;
BEGIN
    SELECT situacao INTO v_sit FROM public.adiantamentos_solicitacoes
     WHERE id = NEW.reference_id::uuid AND tenant_id = NEW.tenant_id FOR UPDATE;
    IF v_sit = 'PAGO' THEN
        RAISE EXCEPTION 'O adiantamento já foi pago: a aprovação não pode mais ser revertida.';
    ELSIF v_sit = 'CANCELADO' AND lower(NEW.status) <> 'rejected' THEN
        RAISE EXCEPTION 'O pedido de adiantamento foi cancelado e não volta para a aprovação.';
    END IF;
    UPDATE public.adiantamentos_solicitacoes
       SET situacao = CASE lower(NEW.status) WHEN 'approved' THEN 'APROVADO' WHEN 'rejected' THEN 'RECUSADO' ELSE 'AGUARDANDO' END,
           motivo = CASE WHEN lower(NEW.status) = 'rejected' THEN NEW.rejected_reason END
     WHERE id = NEW.reference_id::uuid AND tenant_id = NEW.tenant_id AND situacao <> 'CANCELADO';
    RETURN NULL;
END
$function$;
REVOKE ALL ON FUNCTION public.fn_aprovacao_atualiza_adiantamento() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_aprovacao_atualiza_adiantamento AFTER UPDATE OF status ON public.approval_queue
  FOR EACH ROW WHEN (NEW.reference_table = 'adiantamentos_solicitacoes' AND NEW.status IS DISTINCT FROM OLD.status)
  EXECUTE FUNCTION public.fn_aprovacao_atualiza_adiantamento();

-- Aprovado: alguém confirma que pagou. É aqui que o dinheiro sai da conta.
CREATE OR REPLACE FUNCTION public.pagar_adiantamento_aprovado(p_id uuid, p_data date DEFAULT NULL::date, p_conta uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    s        public.adiantamentos_solicitacoes%ROWTYPE;
    v_adi    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO s FROM public.adiantamentos_solicitacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pedido de adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(s.fazenda_id);
    IF s.situacao <> 'APROVADO' THEN
        RAISE EXCEPTION '%', CASE s.situacao
            WHEN 'AGUARDANDO' THEN 'Este adiantamento ainda não foi aprovado e não pode ser pago.'
            WHEN 'RECUSADO'   THEN 'Este adiantamento foi recusado na aprovação e não pode ser pago.'
            WHEN 'PAGO'       THEN 'Este adiantamento já foi pago.'
            ELSE 'Este pedido de adiantamento foi cancelado.' END USING ERRCODE = '22023';
    END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data do adiantamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = COALESCE(p_conta, s.conta_bancaria_id) AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) do adiantamento.' USING ERRCODE = '22023'; END IF;

    v_adi := public.fn_adiantamento_lancar(v_tenant, s.parceiro_id, 'FORNECEDOR', s.valor, v_data, COALESCE(p_conta, s.conta_bancaria_id),
                                           s.descricao, s.contrato_id, s.fazenda_id);
    UPDATE public.adiantamentos_solicitacoes
       SET situacao = 'PAGO', adiantamento_id = v_adi, conta_bancaria_id = COALESCE(p_conta, conta_bancaria_id)
     WHERE id = s.id;
    RETURN jsonb_build_object('id', v_adi, 'valor', s.valor);
END
$function$;
REVOKE ALL ON FUNCTION public.pagar_adiantamento_aprovado(uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pagar_adiantamento_aprovado(uuid, date, uuid) TO authenticated;

-- Desistir antes de pagar: nada saiu do banco, então não há estorno. Tira o item da fila.
CREATE OR REPLACE FUNCTION public.cancelar_pedido_adiantamento(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    s        public.adiantamentos_solicitacoes%ROWTYPE;
    q        record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO s FROM public.adiantamentos_solicitacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pedido de adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(s.fazenda_id);
    IF s.situacao = 'PAGO' THEN
        RAISE EXCEPTION 'Este adiantamento já foi pago. Cancele o adiantamento na lista para estornar.' USING ERRCODE = '22023';
    ELSIF s.situacao = 'CANCELADO' THEN
        RAISE EXCEPTION 'Este pedido já foi cancelado.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.adiantamentos_solicitacoes SET situacao = 'CANCELADO', motivo = v_motivo WHERE id = s.id;
    FOR q IN SELECT id, ciclo, current_stage FROM public.approval_queue
              WHERE tenant_id = v_tenant AND reference_table = 'adiantamentos_solicitacoes' AND reference_id = s.id::text AND status = 'pending'
    LOOP
        INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
        VALUES (v_tenant, q.id, q.ciclo, COALESCE(q.current_stage, 1), 'rejected', auth.uid(), 'Pedido cancelado.');
        UPDATE public.approval_queue SET status = 'rejected', rejected_reason = 'Pedido cancelado.' WHERE id = q.id;
    END LOOP;
END
$function$;
REVOKE ALL ON FUNCTION public.cancelar_pedido_adiantamento(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancelar_pedido_adiantamento(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_pode_ver_aprovacao(p_reference_table text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_modulo('admin_config', 'read')
      OR CASE coalesce(p_reference_table, '')
           WHEN 'contas_pagar'  THEN public.fn_pode_modulo('financeiro_operacoes', 'read')
           WHEN 'adiantamentos_solicitacoes' THEN public.fn_pode_modulo('financeiro_operacoes', 'read')
           WHEN 'pedidos_compra' THEN public.fn_pode_modulo('compras_pedidos', 'read')
           WHEN 'contratos'     THEN public.fn_pode_modulo('comercial_pedidos', 'read')
           WHEN 'pedidos_venda' THEN public.fn_pode_modulo('comercial_pedidos', 'read')
           ELSE false
         END
$function$;

CREATE OR REPLACE FUNCTION public.fn_auditoria_entidades_visiveis()
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(array_agg(DISTINCT e), '{}')
    FROM (VALUES
      ('bovinocultura', 'animais,animal,lotes,lote,pastos,pasto,pesagens,sanidade,eventos_reprodutivos,confinamento,dietas,tratos,leituras_cocho,romaneios,periodos_rebanho'),
      ('financeiro', 'contas_pagar,contas_receber,contas_bancarias,financiamentos,adiantamentos,adiantamentos_solicitacoes,adiantamentos_compensacoes,periodos_contabeis,tenant_config_fiscal,categorias_sistema,notas_entrada,notas_saida'),
      ('comercial', 'pedidos_venda,notas_saida,contratos,contratos_barter,contratos_cronograma,contratos_fixacoes,contratos_hedge,parceiros,romaneios'),
      ('compras', 'pedidos_compra,notas_entrada,parceiros'),
      ('logistica', 'produtos,movimentacoes_estoque'),
      ('frota', 'maquinas,manutencao_frota,manutencao_planos,abastecimentos,frota_apontamentos,frota_bomba_fechamentos,frota_checklist_modelos,frota_checklists,frota_documentos,frota_fretes,frota_liberacoes,frota_lubrificantes,frota_ocorrencias,frota_operacoes_planejadas,frota_operadores,frota_pneu_eventos,frota_pneus,frota_recebimentos_diesel'),
      ('mercado', 'mercado_precos_manuais,hedge_posicoes,hedge_ajustes')
    ) m(modulo, entidades)
    CROSS JOIN LATERAL unnest(string_to_array(m.entidades, ',')) e
   WHERE public.fn_pode_ler_modulo_ou_tela(m.modulo);
$function$;
